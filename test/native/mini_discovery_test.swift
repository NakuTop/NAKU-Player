import Foundation
import Security

private let fixtureID = String(repeating: "b", count: 32)
private let fixtureSecret = String(repeating: "c", count: 32)
private let fixtureNS = NASMovieSession.namespace(serial: "mini-fixture", username: "owner")

private final class TestBrowser: NetServiceBrowser {
    var searches = 0
    override func searchForServices(ofType type: String, inDomain domain: String) {
        precondition(type == "_nakuplay._tcp." && domain == "local.")
        searches += 1
    }
    override func stop() {}
}

private final class TestTV: NetService {
    var starts = 0
    var records = [Data]()
    override var addresses: [Data]? { records }
    override var port: Int { 1234 }
    override func resolve(withTimeout timeout: TimeInterval) { starts += 1 }
    override func stop() {}

    func add(_ host: String) {
        var socket = sockaddr_in()
        socket.sin_family = sa_family_t(AF_INET)
        precondition(inet_pton(AF_INET, host, &socket.sin_addr) == 1)
        records.append(withUnsafeBytes(of: &socket) { Data($0) })
    }
}

private final class TestNAS: URLProtocol {
    static var ticket = [String: Any]()
    static var beforeReply: (() -> Void)?
    static var reads = 0
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let url = request.url!
        precondition(url.host == "nas.invalid" && request.httpMethod == "GET")
        let response: [String: Any]
        switch url.lastPathComponent {
        case "sn": response = ["code": 200, "data": ["sn": "mock-device"]]
        case "user": response = ["code": 200, "data": ["username": "owner", "uid": 42]]
        case "common": response = ["code": 200, "data": ["common": ["serial": "mini-fixture"]]]
        case "getHomeShare": response = ["code": 200, "data": ["path": "/home/mock"]]
        case "downloadFile":
            let path = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "paths" }?.value
            precondition(path == "/home/mock/NakuPlayer/sync-v1/\(fixtureNS)/cast-\(fixtureID).json")
            Self.reads += 1
            response = Self.ticket
            Self.beforeReply?()
        default: fatalError("Unexpected NAS operation")
        }
        let data = try! JSONSerialization.data(withJSONObject: response)
        client!.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: 200,
            httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client!.urlProtocol(self, didLoad: data)
        client!.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@main
struct MiniDiscoveryFixtures {
    static func main() async throws {
        let browser = TestBrowser()
        var changes = [String]()
        let mini = NakuMiniDiscovery(makeBrowser: { browser }) { event, data in
            precondition(data["id"] as? String == fixtureID)
            if event == "found" {
                precondition(data["host"] as? String == "192.168.1.35" && data["port"] as? Int == 1234)
            }
            changes.append(event)
        }
        precondition(browser.searches == 0)
        mini.start()
        mini.start()
        precondition(browser.searches == 1)
        for id in ["../", fixtureID + "\n", fixtureID.uppercased(), ""] {
            let invalid = TestTV(domain: "local.", type: "_nakuplay._tcp.", name: "Naku-" + id)
            mini.netServiceBrowser(browser, didFind: invalid, moreComing: false)
            precondition(invalid.starts == 0)
        }
        let tv = TestTV(domain: "local.", type: "_nakuplay._tcp.", name: "Naku-" + fixtureID)
        mini.netServiceBrowser(browser, didFind: tv, moreComing: false)
        precondition(tv.starts == 1)
        tv.add("127.0.0.1")
        tv.add("8.8.8.8")
        tv.records.append(Data([0]))
        mini.netServiceDidResolveAddress(tv)
        precondition(changes.isEmpty)
        tv.add("192.168.1.35")
        mini.netServiceDidResolveAddress(tv)
        mini.netServiceDidResolveAddress(tv)
        mini.netServiceBrowser(browser, didRemove: tv, moreComing: false)
        mini.netServiceDidResolveAddress(tv)
        precondition(changes == ["found", "lost"])
        mini.stop()
        mini.netServiceBrowser(browser, didFind: tv, moreComing: false)
        precondition(tv.starts == 1)
        print("PASS explicit Bonjour lifecycle, LAN-only addresses, deduplication, lost and stale callbacks")

        precondition(NASMovieCredentialStore(server: false).service == "com.nakutop.naku.nas-movies.credentials")
        precondition(NASMovieCredentialStore(server: true).service != NASMovieCredentialStore(server: false).service)
        let key = SecKeyCreateRandomKey([kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
            kSecAttrKeySizeInBits as String: 2048] as CFDictionary, nil)!
        let bytes = SecKeyCopyExternalRepresentation(SecKeyCopyPublicKey(key)!, nil)! as Data
        let pem = "-----BEGIN RSA PUBLIC KEY-----\n" + bytes.base64EncodedString() + "\n-----END RSA PUBLIC KEY-----"
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [TestNAS.self]
        let client = NASMovieSession(transport: URLSession(configuration: config),
                                     loadSavedLogin: { fatalError("Unexpected login restore") })
        _ = try await client.adoptQRPayload(["token": "fixture", "public_key": pem, "uid": 42],
            target: URL(string: "https://nas.invalid")!, expectedDeviceHint: "mock-device", remember: nil)
        let expires = Int64(Date().timeIntervalSince1970 * 1000) + 60_000
        let valid: [String: Any] = ["namespace": fixtureNS, "secret": fixtureSecret, "expires": expires, "unused": true]
        TestNAS.ticket = valid
        let ticket = try await client.castSecret(expected: fixtureNS, id: fixtureID)
        precondition(ticket["namespace"] as? String == fixtureNS && ticket["secret"] as? String == fixtureSecret)
        precondition(ticket["expires"] as? Int64 == expires && ticket.count == 3)
        func reject(_ namespace: String, _ id: String) async {
            do {
                _ = try await client.castSecret(expected: namespace, id: id)
                fatalError("Invalid ticket accepted")
            } catch {}
        }
        await reject("other", fixtureID)
        await reject(fixtureNS, fixtureID + "/../")
        precondition(TestNAS.reads == 1)
        for invalid in [["namespace": "other"], ["secret": "wrong"], ["expires": 1000]] as [[String: Any]] {
            TestNAS.ticket = valid.merging(invalid) { _, new in new }
            await reject(fixtureNS, fixtureID)
        }
        TestNAS.ticket = valid
        TestNAS.beforeReply = {
            let done = DispatchSemaphore(value: 0)
            Task.detached { _ = await client.logout(); done.signal() }
            precondition(done.wait(timeout: .now() + 3) == .success)
        }
        await reject(fixtureNS, fixtureID)
        await reject(fixtureNS, fixtureID)
        precondition(TestNAS.reads == 5)
        print("PASS private read-only NAS ticket, account isolation, expiry, invalid credentials and concurrent logout")
    }
}

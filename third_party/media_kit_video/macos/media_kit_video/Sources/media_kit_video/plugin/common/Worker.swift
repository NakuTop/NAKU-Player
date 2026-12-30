import Foundation

// https://stackoverflow.com/questions/49043257/how-to-ensure-to-run-some-code-on-same-background-thread/49075382#49075382
class Worker {
  public typealias Job = () -> Void

  private let semaphore = DispatchSemaphore(value: 0)
  private let lock = NSRecursiveLock()
  private var thread: Thread!
  private var queue = [(frame: Bool, job: Job)]()
  private var canceled: Bool = false

  init() {
    thread = Thread(block: loop)
    thread.start()
  }

  public func cancel() {
    signalCancel()
    thread.cancel()
  }

  // Adjacent mpv requests can share one redraw. Never collapse a request
  // across a resize, snapshot, or teardown, or into an in-flight frame.
  public func enqueue(frame: Bool = false, _ job: @escaping Job) {
    let accepted = locked {
      if canceled || (frame && queue.last?.frame == true) { return false }
      queue.append((frame, job))
      return true
    }
    if accepted { semaphore.signal() }
  }

  private func loop() {
    while true {
      semaphore.wait()

      guard let job = getFirstJob() else { return }
      autoreleasepool { job() }
    }
  }

  private func signalCancel() {
    locked {
      canceled = true
      queue.removeAll()
    }

    semaphore.signal()
  }

  private func getFirstJob() -> Job? {
    let job = locked {
      if canceled || queue.isEmpty { return nil as Job? }
      return queue.removeFirst().job
    }

    return job
  }

  private func locked<T>(do block: () -> T) -> T {
    lock.lock()
    defer {
      lock.unlock()
    }

    return block()
  }
}

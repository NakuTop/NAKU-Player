import Darwin

#if SWIFT_PACKAGE
  import Mpv
#endif

public class MPVVideoOutParams {
  public let dw: Int64
  public let dh: Int64
  public let rotate: Int64

  init(
    dw: Int64,
    dh: Int64,
    rotate: Int64
  ) {
    self.dw = dw
    self.dh = dh
    self.rotate = rotate
  }

  public static let empty = MPVVideoOutParams(
    dw: 0,
    dh: 0,
    rotate: 0
  )

  public static func fromMPVNodeList(
    _ map: mpv_node_list
  ) -> MPVVideoOutParams {
    var dw: Int64 = 0
    var dh: Int64 = 0
    var rotate: Int64 = 0

    // Avoid bridging the entire property map to Swift strings every frame.
    guard map.num > 0, let keys = map.keys, let values = map.values else { return .empty }
    for i in 0..<Int(map.num) {
      let value = values[i]
      guard value.format == MPV_FORMAT_INT64, let key = keys[i] else { continue }
      if strcmp(key, "dw") == 0 {
        dw = value.u.int64
      } else if strcmp(key, "dh") == 0 {
        dh = value.u.int64
      } else if strcmp(key, "rotate") == 0 {
        rotate = value.u.int64
      }
    }

    return MPVVideoOutParams(
      dw: dw,
      dh: dh,
      rotate: rotate
    )
  }
}

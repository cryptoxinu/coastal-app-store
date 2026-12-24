import CZlib

/// Apple's one-call raw DEFLATE decoder on top of zlib, so the bench reads the bundled timetables on Linux.
public struct compression_algorithm: Sendable { let raw: Bool }
public let COMPRESSION_ZLIB = compression_algorithm(raw: true)

public func compression_decode_buffer(_ target: UnsafeMutablePointer<UInt8>, _ capacity: Int, _ source: UnsafePointer<UInt8>, _ size: Int,
                                      _ scratch: UnsafeMutableRawPointer?, _ algorithm: compression_algorithm) -> Int {
    var stream = z_stream()
    stream.next_in = UnsafeMutablePointer(mutating: source)
    stream.avail_in = UInt32(size)
    stream.next_out = target
    stream.avail_out = UInt32(capacity)
    guard inflateInit2_(&stream, -15, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else { return 0 }
    defer { inflateEnd(&stream) }
    let result = inflate(&stream, Z_FINISH)
    return result == Z_STREAM_END || result == Z_BUF_ERROR ? Int(stream.total_out) : 0
}

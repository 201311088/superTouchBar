import Foundation

enum Log {
    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss.SSS"
        return f
    }()

    private static let queue = DispatchQueue(label: "supertouchbar.log")

    static func write(_ level: String, _ tag: String, _ message: String) {
        let ts = formatter.string(from: Date())
        let line = "\(ts) \(level) [\(tag)] \(message)\n"
        queue.async {
            FileHandle.standardError.write(Data(line.utf8))
        }
    }

    static func debug(_ tag: String, _ message: @autoclosure () -> String) {
        #if DEBUG
        write("DEBUG", tag, message())
        #endif
    }
    static func info(_ tag: String, _ message: @autoclosure () -> String) {
        write(" INFO", tag, message())
    }
    static func warn(_ tag: String, _ message: @autoclosure () -> String) {
        write(" WARN", tag, message())
    }
    static func error(_ tag: String, _ message: @autoclosure () -> String) {
        write("ERROR", tag, message())
    }
}

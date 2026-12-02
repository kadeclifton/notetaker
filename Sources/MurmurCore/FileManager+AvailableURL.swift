import Foundation

extension FileManager {
    /// `folder/fileName`, or "name 2.ext", "name 3.ext" … when that is taken, so a new file never
    /// replaces an existing one.
    func availableURL(in folder: URL, fileName: String) -> URL {
        let name = fileName as NSString
        let base = name.deletingPathExtension
        let suffix = name.pathExtension.isEmpty ? "" : "." + name.pathExtension
        var url = folder.appendingPathComponent(fileName)
        var n = 2
        while fileExists(atPath: url.path) {
            url = folder.appendingPathComponent("\(base) \(n)\(suffix)")
            n += 1
        }
        return url
    }
}

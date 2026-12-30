import Foundation

@main
struct BooksMain {
    static func main() {
        var bad = bookTests()
        if CommandLine.arguments.count > 1 {
            print("Real files")
            bad += realBooks(CommandLine.arguments[1])
        }
        exit(bad == 0 ? 0 : 1)
    }
}

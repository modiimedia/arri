import Foundation
import ArriClient
import SwiftCodegenReference

@main
struct Main {
    static func main() async throws {
        let client = try ExampleClient(ArriClientConfig(
            baseURL: "http://localhost:3000",
            headers: { [:] }
        ))
        let book = try? await client.books.getBook(BookParams(bookId: "12345"))
        print("GOT RESPONSE: \(String(describing: book))")
        var count = 0
        do {
            for try await book in client.books.watchBook(BookParams(bookId: "12345")) {
                print("NEW BOOK: \(book)")
                count += 1
                if count >= 10 { break }
            }
        } catch {
            print("STREAM ERROR: \(error)")
        }
        await client.close()
    }
}

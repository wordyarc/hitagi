import Foundation

@main
enum HitagiCLI {
  static func main() {
    let message = "hitagi-cli: talking to the hitagi app is not implemented yet\n"
    FileHandle.standardError.write(Data(message.utf8))
    exit(1)
  }
}

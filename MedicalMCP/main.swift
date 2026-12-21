import Foundation

// medical-mcp: the Medical library, read over the Model Context Protocol.
//
// A client on this Mac (Claude Desktop, Claude Code, …) starts this program
// and talks to it on standard input and output. It finds the library the way
// the application does — MEDICAL_LIBRARY, else the application's setting.
// It reads the library and never writes it: changes an assistant makes go to
// the library's queue, and Medical applies them (DECISIONS п. 12).
// Diagnostics go to standard error; standard output carries protocol messages
// and nothing else.

let root = ArchiveReader.libraryLocation()
FileHandle.standardError.write(Data("medical-mcp: library \(root.path(percentEncoded: false))\n".utf8))

let reader = ArchiveReader(root: root)
let readTools = ReadTools(reader: reader)
let server = MCPServer(tools: readTools, writeTools: WriteTools(reader: reader, readTools: readTools))
server.run()

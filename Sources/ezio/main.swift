// main.swift - CLI entry point
import ArgumentParser
import Foundation
import Darwin

struct Ezio: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "ezio",
        abstract: "A fast, scriptable navigator for the macOS IORegistry.",
        discussion: """
            The best way to use ezio is in a 2-phase workflow:

            DISCOVER --> COLLECT

            DISCOVER: Find the strings you need (3 ways):

              1. Interactive shell (best for exploration, like dscl or scutil):

                  ezio -i
                    > ls, cd, read, get, find

              2. Bare search (matches node class (ioreg -c), and / or name (ioreg -n), and / or property key (ioreg -k)):

                  ezio AppleSmartBattery              # find node, see its location
                  ezio AppleSmartBattery -p           # find node + show all properties
                  ezio AppleSmartBattery -p -C        # find node + properties + full recursive child tree
                  ezio AppleSmartBattery -p -C -F     # find node + properties + folded, enumerated child list
                  ezio AppleRawBatteryVoltage         # find any node that has this key

                  -p    - full properties bag of the matched node.
                  -C    - full recursive children tree below the matched node.
                  -C -F - folded, enumerated list of children showing how many children each node has.

                  Names with characters other than letters, digits, _ - . : (e.g. spaces or
                  parentheses, as in "RTBuddy(SMC)") must be quoted: ezio '"RTBuddy(SMC)"'

              3. Scoped search (XPath-style path expressions):

                  ezio '/IOService//[AppleSmartBattery]'          # by class
                  ezio '/IOService//[contains(@name,"Battery")]'  # substring on name
                  ezio '/IOService//[contains(@class,"CPU")]'     # substring on class
                  ezio '/IOService//[@id=0x100000300]'            # by registry ID
                  ezio '/IOService//J516sAP' -C -F                # list immediate children of a node, enumerated
                  ezio '/IOService//J516sAP/[3]'                  # navigate to 3rd child by position
                  ezio '/IOService//J516sAP/[3]' -p               # show properties of the 3rd child

            COLLECT: Once a node and target key / value is discovered, extract it.

              1. Parsing / Scripting:

                  % ezio '/IOService//AppleSmartBattery/@CurrentCapacity' -S
                  100

                  % ezio '/IOService//[IOPlatformExpertDevice]/@IOPlatformUUID' -S
                  1Z848BE8-E47F-5354-9D90-Z20450BE4CF9

                  % ezio '/IOService//AppleSmartBattery/@AppleRawBatteryVoltage' -S
                  12819

                  % ezio product-name -S
                  MacBook Pro (16-inch, Nov 2023)

            The -S flag attempts to print the raw value with no formatting. ezio converts data values stored in the IORegistry as raw bytes to plain text.
            """,
        version: "2.0.0"
    )

    @Argument(help: "Path expression or bare name to search.")
    var path: String?

    @Flag(name: [.customShort("i"), .customLong("interactive")], help: "Enter interactive shell mode")
    var interactive: Bool = false

    @Flag(name: [.customShort("P"), .customLong("planes")], help: "List all IORegistry planes")
    var planes: Bool = false

    @Flag(name: [.customShort("C"), .customLong("children")], help: "Show expansion of selected node")
    var children: Bool = false

    @Flag(name: [.customShort("F"), .customLong("fold")], help: "Show folded, enumerated child nodes")
    var fold: Bool = false

    @Flag(name: [.customShort("p"), .customLong("properties")], help: "Show properties bag")
    var properties: Bool = false

    @Flag(name: [.customShort("S"), .customLong("string")], help: "Extract raw value without breadcrumbs")
    var stringOnly: Bool = false

    @Flag(name: .customLong("stdin"), help: "Read ioreg -a -l -p <plane> plist output from stdin, as the plane named in the path (default IOService)")
    var useStdin: Bool = false

    func run() throws {
        // Planes listing
        if planes {
            for (name, desc) in planeList {
                print("  \(name.padding(toLength: 16, withPad: " ", startingAt: 0))  \(desc)")
            }
            return
        }

        // Interactive mode reads its own commands from stdin, so it must never
        // let the piped-stdin detection below consume that input first.
        if interactive {
            let loader: (String) throws -> IORegNode = { plane in
                let data = try loadPlaneData(plane: plane, stdinData: nil)
                return try parsePlane(data: data)
            }
            runInteractive(planeLoader: loader)
            return
        }

        // stdin is read only when --stdin is given, so ezio never consumes
        // input meant for a surrounding script (e.g. a `while read` loop).
        let stdinData: Data?
        if useStdin {
            let data = FileHandle.standardInput.readDataToEndOfFile()
            guard !data.isEmpty else {
                fputs("error: --stdin given but stdin is empty\n", stderr)
                throw ExitCode.failure
            }
            stdinData = data
        } else {
            stdinData = nil
        }

        // Plane loader: loads on demand, uses stdin data if available
        let loader: (String) throws -> IORegNode = { plane in
            let data = try loadPlaneData(plane: plane, stdinData: stdinData)
            return try parsePlane(data: data)
        }

        // No argument: show help
        guard let pathStr = path else {
            throw CleanExit.helpRequest()
        }

        // Parse path expression
        let expr: PathExpr
        do {
            expr = try PathParser.parse(pathStr)
        } catch {
            fputs("error: \(error)\n", stderr)
            throw ExitCode.failure
        }

        // Evaluate
        let result: EvalResult
        do {
            result = try evaluate(expr: expr, planeLoader: loader)
        } catch {
            fputs("error: \(error)\n", stderr)
            throw ExitCode.failure
        }

        // Render
        switch renderResult(result, showProperties: properties, showChildren: children, foldChildren: fold, stringOnly: stringOnly) {
        case .rendered:
            return
        case .noMatches:
            fputs("No matches found.\n", stderr)
            throw ExitCode.failure
        case .noScalar:
            fputs("error: -S requires a property key match or /@key selector\n", stderr)
            throw ExitCode.failure
        }
    }
}

Ezio.main()

# ezio

## Description

A fast, scriptable navigator for the macOS IORegistry.

## Why

`ioreg` is the traditional CLI for the macOS IORegistry. It's powerful, but not easy to use. The purpose of `ezio` is to make searching for key / values and strings that Mac admins may want to extract from `ioreg` faster and easier.

Text parsing CLI binaries like `awk`, `grep`, or `sed` are often used to hack `ioreg -l` output, which generates unnecessary processing and can make pipes or logic in scripts brittle and difficult to maintain.

## Install

**Signed installer package** - download the latest `.pkg` from [Releases](https://github.com/nonpunctual/ezio/releases/latest), then double-click it, or install from the terminal:

```sh
sudo installer -pkg ~/Downloads/ezio-*.pkg -target /
```

Installs `ezio` to `/usr/local/bin/ezio`. Signed with a Developer ID and notarized by Apple.

**Build from source:**

```sh
git clone https://github.com/nonpunctual/ezio.git
cd ezio
swift build -c release
sudo cp .build/release/ezio /usr/local/bin/ezio
```

Requires macOS 13+ and Swift 5.9+.

## Usage

```sh
ezio [<path>] [-i] [-P] [-C] [-F] [-p] [-S] [--stdin] [--version] [-h]

ARGUMENTS:

  <path>                 Path expression or bare name to search.

OPTIONS:

  -i, --interactive       Enter interactive shell mode
  -P, --planes            List all IORegistry planes
  -C, --children          Show expansion of selected node
  -F, --fold              Show folded, enumerated child nodes
  -p, --properties        Show properties bag
  -S, --string            Extract raw value without breadcrumbs
      --stdin             Read ioreg -a -l -p <plane> plist output from stdin,
                          as the plane named in the path (default IOService)
      --version           Show the version
  -h, --help              Show help information
```

`ezio` reads stdin only when `--stdin` is given, so it never consumes input meant for a surrounding script. The plane named in the path labels the piped data: `ioreg -a -l -p IOUSB | ezio '/IOUSB//Name' --stdin`.

### Interactive shell commands

| Command | Description |
|---|---|
| `ls` | list children (numbered) |
| `cd <name\|number>` | enter child node or plane: an exact name wins, then a number, then a unique name prefix (case-insensitive); an ambiguous prefix lists the matches |
| `cd ..` | go up one level |
| `cd /` | return to IORegistry root |
| `info` | current node identity |
| `read` | show all properties |
| `keys` | list property key names |
| `get <key>` | show raw value of a property |
| `find <term>` | search from current node |
| `pwd` | show current path |
| `quit` | exit |

### Path syntax reference

| Syntax | Function |
|---|---|
| `ezio Name` | recursive search - matches name, class, or property key |
| `/IOService` | select a plane |
| `/IOService/J516sAP` | navigate by node name |
| `/IOService//Name` | recursive search by name (strict) |
| `/IOService//[ClassName]` | search by class (shorthand) |
| `/IOService//[@class=Name]` | search by class (explicit) |
| `/IOService//[@name=Name]` | search by name (explicit) |
| `/IOService//[contains(@name,"x")]` | substring match on name |
| `/IOService//[contains(@class,"x")]` | substring match on class |
| `/IOService//[@id=0x...]` | match by registry ID |
| `/IOService//Node/@key` | select a property value |
| `/IOService//Node/[n]` | select the nth child by node number - index starts at 1; `[0]` and negative numbers are an error |

## Methodology

The best way to use `ezio` is in a 2-phase workflow:

**DISCOVER --> COLLECT**

### DISCOVER

Find the strings you need - 3 ways.

**1. Interactive shell** - best for exploration, like `dscl` or `scutil`:

```sh
ezio -i
  > ls, cd, read, get, find
```

**2. Bare search** - matches node class (`ioreg -c`), and / or name (`ioreg -n`), and / or property key (`ioreg -k`):

```sh
ezio AppleSmartBattery              # find node, see its location
ezio AppleSmartBattery -p           # find node + show all properties
ezio AppleSmartBattery -p -C        # find node + properties + full recursive child tree
ezio AppleSmartBattery -p -C -F     # find node + properties + folded, enumerated child list
ezio AppleRawBatteryVoltage         # find any node that has this key
```

- `-p` - full properties bag of the matched node.
- `-C` - full recursive children tree below the matched node.
- `-C -F` - folded, enumerated list of children showing how many children each node has.

Names with characters other than letters, digits, `_` `-` `.` `:` (e.g. spaces or parentheses, as in `RTBuddy(SMC)`) must be quoted: `ezio '"RTBuddy(SMC)"'`

**3. Scoped search** - XPath-style path expressions:
```sh
ezio '/IOService//[AppleSmartBattery]'          # by class
ezio '/IOService//[contains(@name,"Battery")]'  # substring on name
ezio '/IOService//[contains(@class,"CPU")]'     # substring on class
ezio '/IOService//[@id=0x100000300]'            # by registry ID
ezio '/IOService//J516sAP' -C -F                # list immediate children of a node, enumerated
ezio '/IOService//J516sAP/[3]'                  # navigate to 3rd child by position
ezio '/IOService//J516sAP/[3]' -p               # show properties of the 3rd child
```

### COLLECT

**Parsing** - Once a node and target key / value is discovered, extract it:

```sh
% ezio '/IOService//AppleSmartBattery/@CurrentCapacity' -S
100

% ezio '/IOService//[IOPlatformExpertDevice]/@IOPlatformUUID' -S
1Z848BE8-E47F-5354-9D90-Z20450BE4CF9

% ezio '/IOService//AppleSmartBattery/@AppleRawBatteryVoltage' -S
12819

% ezio product-name -S
MacBook Pro (16-inch, Nov 2023)
```

The `-S` flag prints the raw value with no formatting. It requires a property key match - either a `/@key` selector in the path, or a bare search term that matches on a property key. Using `-S` on a name/class-only match is an error. `ezio` converts data values stored in the IORegistry as raw bytes to plain text. Fixed-width fields padded with trailing NUL bytes (such as `serial-number` or `model-number`) are converted too. Unsigned 64-bit values print in full.

When nothing matches, `ezio` writes `No matches found.` to stderr and exits with status 1, so `value="$(ezio key -S)"` stays empty on a miss. An unterminated quote in a path is an error.

## More examples

**Interactive shell** - example of an actual unfolded "path" with key / value extraction:
```
IORegistry> ls
    1  IOService
    2  IOPower
    3  IODeviceTree
    4  IOUSB
    5  IOAudio
    6  IOFireWire
IORegistry> cd IOService
  loading IOService...
IOService> ls
    1  J516sAP                                   <IOPlatformExpertDevice>  (8 children)
IOService> cd J516sAP
IOService/J516sAP> read
  #address-cells: <02 00 00 00>
  #size-cells: <02 00 00 00>
  AAPL,phandle: <01 00 00 00>
  IOBusyInterest: "IOCommand is not serializable"
  IOConsoleSecurityInterest: "IOCommand is not serializable"
  IOGeneralInterest: "IOCommand is not serializable"
  IONWInterrupts: "IONWInterrupts"
  IOObjectRetainCount: 39
  IOPlatformSerialNumber: "Z4W9WXVN5X"
  IOPlatformUUID: "1Z848BEX-E47F-5354-8D90-Z30450BE4CG9"
  IOPolledInterface: "AppleARMWatchdogTimerHibernateHandler is not serializable"
  IOServiceBusyState: 0
  IOServiceBusyTime: 159135702291
  IOServiceState: 30
  clock-frequency: <00 36 6e 01>
  compatible: <4b 35 32 36 53 41 50 00 4d 66 73 31 35 2c 37 00 ...> (25 bytes)
  config-number: <00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 ...> (64 bytes)
  country-of-origin: "CHN"
  device-tree-tag: "EmbeddedDeviceTrees-11156.81.3"
  device_type: "bootrom"
  manufacturer: "Apple Inc."
  mlb-serial-number: "FV0000000000000AB"
  model: "Mac15,7"
  model-config: "ICT;MoPED=0xDEE20C1D51321D3211724D3342F1D3B628F6C7C7"
  model-number: "MRY41"
  name: "device-tree"
  platform-name: "t6031"
  region-info: "LL/A"
  regulatory-model-number: "A2991"
  secure-root-prefix: "md"
  serial-number: "Z4W9WXVN5X"
  target-sub-type: "J516sAP"
  target-type: "J516s"
  time-stamp: "Wed Jan 28 20:41:33 PST 2026"
IOService/J516sAP> get IOPlatformSerialNumber
Z4W9WXVN5X
```

**Xpath-style array mapping** - see enumerated child nodes and the number of child nodes in each node below:
```sh
% ezio '/IOService//J516sAP' -C -F
J516sAP <IOPlatformExpertDevice> [0x1000002b6]
  IOService > Root > J516sAP
  Children (8):
    1  options                                   <IODTNVRAM>  (4 children)
    2  AppleARMPE                                <AppleARMPE>  (42 children)
    3  IOResources                               <IOResources>  (51 children)
    4  IOUserResources                           <IOUserResources>  (1 children)
    5  IOUserServer(com.apple.bcmwlan-0x100000d  <IOUserServer>
    6  IOUserServer(com.apple.IOUserDockChannel  <IOUserServer>
    7  IOUserServer(com.apple.driverkit.AppleUs  <IOUserServer>
    8  IOUserServer(com.apple.IOUserBluetoothSe  <IOUserServer>
```

```sh
% ezio '/IOService//J516sAP/[2]/@CFBundleIdentifier' -S
com.apple.driver.AppleARMPlatform
```

**Scripting** - `ezio` is a drop-in replacement for `ioreg | PlistBuddy` pipelines:

```sh
# Before
model="$(/usr/libexec/PlistBuddy -c 'print 0:product-name' /dev/stdin <<< "$(/usr/sbin/ioreg -ar -k product-name)")"

# After
model="$(ezio product-name -S)"
```

```sh
# Before
UUID="$(/usr/libexec/PlistBuddy -c 'print 0:IOPlatformUUID' /dev/stdin <<< "$(/usr/sbin/ioreg -ar -d1 -k IOPlatformUUID)")"

# After
UUID="$(ezio '/IOService//[IOPlatformExpertDevice]/@IOPlatformUUID' -S)"
```

## License

MIT

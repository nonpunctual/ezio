// PathParser.swift - Tokenize and parse XPath-style path expressions
import Foundation

// MARK: - AST types

struct PathExpr {
    var plane: String
    var steps: [PathStep]
    var propertySelect: String?
    var isImplicitSearch: Bool = false
    var implicitTerm: String?   // the bare search term, for three-dimension discovery
    var implicitPredicates: [Predicate] = []  // predicates filtering the implicit search's own results
}

enum PathStep {
    case direct(NodeMatcher, [Predicate])
    case recursive(NodeMatcher, [Predicate])
}

enum NodeMatcher {
    case name(String)
    case wildcard
    case implicit(String)  // bare-name discovery: matches node name, class, or property key
}

enum Predicate {
    case nameEquals(String)
    case classEquals(String)
    case classContains(String)
    case idEquals(UInt64)
    case nameContains(String)
    case propertyExists(String)
    case propertyEquals(String, String)
    case position(Int)  // [n] - select nth child (1-based)
}

// MARK: - Errors

enum PathError: Error, CustomStringConvertible {
    case empty
    case unexpectedCharacter(Character)
    case unterminatedString
    case unexpectedToken(String)
    case expectedName
    case expectedStringValue
    case expectedRBracket
    case expectedRParen
    case expectedLParen
    case expectedComma
    case expectedAt
    case invalidPredicate(String)

    var description: String {
        switch self {
        case .empty:                    return "empty path"
        case .unexpectedCharacter(let c): return "unexpected character '\(c)'"
        case .unterminatedString:       return "unterminated quoted string"
        case .unexpectedToken(let t):   return "unexpected token '\(t)'"
        case .expectedName:             return "expected a name or wildcard"
        case .expectedStringValue:      return "expected a string value"
        case .expectedRBracket:         return "expected ']'"
        case .expectedRParen:           return "expected ')'"
        case .expectedLParen:           return "expected '('"
        case .expectedComma:            return "expected ','"
        case .expectedAt:               return "expected '@'"
        case .invalidPredicate(let m):  return "invalid predicate: \(m)"
        }
    }
}

// MARK: - Tokens

private enum Token: Equatable, CustomStringConvertible {
    case slash
    case doubleSlash
    case at
    case asterisk
    case openBracket
    case closeBracket
    case openParen
    case closeParen
    case equals
    case comma
    case identifier(String)
    case quotedString(String)
    case hexNumber(UInt64)

    var description: String {
        switch self {
        case .slash:                 return "/"
        case .doubleSlash:           return "//"
        case .at:                    return "@"
        case .asterisk:              return "*"
        case .openBracket:           return "["
        case .closeBracket:          return "]"
        case .openParen:             return "("
        case .closeParen:            return ")"
        case .equals:                return "="
        case .comma:                 return ","
        case .identifier(let s):     return s
        case .quotedString(let s):   return "\"\(s)\""
        case .hexNumber(let v):      return String(format: "0x%x", v)
        }
    }
}

// MARK: - Tokenizer

private func tokenize(_ input: String) throws -> [Token] {
    var tokens: [Token] = []
    var i = input.startIndex

    while i < input.endIndex {
        let ch = input[i]
        switch ch {
        case "/":
            let j = input.index(after: i)
            if j < input.endIndex && input[j] == "/" {
                tokens.append(.doubleSlash)
                i = input.index(after: j)
            } else {
                tokens.append(.slash)
                i = j
            }
        case "*":
            tokens.append(.asterisk)
            i = input.index(after: i)
        case "@":
            tokens.append(.at)
            i = input.index(after: i)
        case "[":
            tokens.append(.openBracket)
            i = input.index(after: i)
        case "]":
            tokens.append(.closeBracket)
            i = input.index(after: i)
        case "(":
            tokens.append(.openParen)
            i = input.index(after: i)
        case ")":
            tokens.append(.closeParen)
            i = input.index(after: i)
        case "=":
            tokens.append(.equals)
            i = input.index(after: i)
        case ",":
            tokens.append(.comma)
            i = input.index(after: i)
        case "\"", "'":
            let quote = ch
            var j = input.index(after: i)
            var str = ""
            while j < input.endIndex && input[j] != quote {
                str.append(input[j])
                j = input.index(after: j)
            }
            guard j < input.endIndex else { throw PathError.unterminatedString }
            j = input.index(after: j)
            tokens.append(.quotedString(str))
            i = j
        case " ", "\t":
            i = input.index(after: i)
        default:
            guard ch.isLetter || ch.isNumber || ch == "_" || ch == "-" || ch == "." || ch == ":" else {
                throw PathError.unexpectedCharacter(ch)
            }
            var j = i
            var word = ""
            while j < input.endIndex {
                let c = input[j]
                if c.isLetter || c.isNumber || c == "_" || c == "-" || c == "." || c == ":" {
                    word.append(c)
                    j = input.index(after: j)
                } else {
                    break
                }
            }
            if word.lowercased().hasPrefix("0x"),
               let val = UInt64(word.dropFirst(2), radix: 16) {
                tokens.append(.hexNumber(val))
            } else {
                tokens.append(.identifier(word))
            }
            i = j
        }
    }
    return tokens
}

// MARK: - Parser

private let defaultPlane = "IOService"

struct PathParser {
    private let tokens: [Token]
    private var pos: Int = 0

    private var current: Token? { pos < tokens.count ? tokens[pos] : nil }
    private var atEnd: Bool { pos >= tokens.count }

    static func parse(_ input: String) throws -> PathExpr {
        let trimmed = input.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty { throw PathError.empty }
        let toks = try tokenize(trimmed)
        var parser = PathParser(tokens: toks)
        let expr = try parser.parsePath()
        if !parser.atEnd {
            throw PathError.unexpectedToken(parser.current!.description)
        }
        return expr
    }

    private mutating func advance() { pos += 1 }

    // Consumes "@propName" (the `@` must already be current) and returns the property name.
    private mutating func parseAtProperty() throws -> String {
        advance()  // consume @
        guard case .identifier(let p)? = current else { throw PathError.expectedName }
        advance()
        return p
    }

    // MARK: Top-level dispatch

    private mutating func parsePath() throws -> PathExpr {
        switch current {
        case .slash:
            advance()
            return try parseAfterLeadingSlash()
        case .doubleSlash:
            advance()
            return try parseDoubleSlashRoot()
        case .identifier(let name), .quotedString(let name):
            advance()
            // Bare name: discovery mode - matches name, class, and property keys.
            // Predicates filter the implicit search's own results (the evaluator applies
            // them directly to those matches); further steps navigate below each result.
            let preds = try parsePredicates()
            let (moreSteps, morePropSel) = try parseMoreSteps()
            return PathExpr(
                plane: defaultPlane,
                steps: moreSteps,
                propertySelect: morePropSel,
                isImplicitSearch: true,
                implicitTerm: name,
                implicitPredicates: preds
            )
        case .asterisk, .openBracket:
            // Bare "*" or bare "[ClassName]" - wildcard recursive search in the default plane
            if case .asterisk? = current { advance() }
            let preds = try parsePredicates()
            let (more, propSel) = try parseMoreSteps()
            return PathExpr(
                plane: defaultPlane,
                steps: [.recursive(.wildcard, preds)] + more,
                propertySelect: propSel,
                isImplicitSearch: false,
                implicitTerm: nil
            )
        default:
            throw PathError.expectedName
        }
    }

    // Called after consuming the opening /
    private mutating func parseAfterLeadingSlash() throws -> PathExpr {
        if atEnd {
            // Just "/" - show default plane root
            return PathExpr(plane: defaultPlane, steps: [], propertySelect: nil, isImplicitSearch: false)
        }
        switch current {
        case .identifier(let first) where knownPlanes.contains(first):
            advance()
            return try parseAfterPlane(first)
        case .identifier, .asterisk:
            // /someName or /* - direct child of the default plane root
            let step = try parseNameOrWildcard(recursive: false)
            var steps = [step]
            let (more, propSel) = try parseMoreSteps()
            steps += more
            return PathExpr(plane: defaultPlane, steps: steps, propertySelect: propSel, isImplicitSearch: false)
        case .at:
            // /@prop - property on the default plane root
            let p = try parseAtProperty()
            return PathExpr(plane: defaultPlane, steps: [], propertySelect: p, isImplicitSearch: false)
        default:
            throw PathError.expectedName
        }
    }

    // Called after consuming // at the start
    private mutating func parseDoubleSlashRoot() throws -> PathExpr {
        let step = try parseNameOrWildcard(recursive: true)
        var steps = [step]
        let (more, propSel) = try parseMoreSteps()
        steps += more
        return PathExpr(plane: defaultPlane, steps: steps, propertySelect: propSel, isImplicitSearch: false)
    }

    // Called after consuming /PlaneName
    private mutating func parseAfterPlane(_ plane: String) throws -> PathExpr {
        if atEnd {
            return PathExpr(plane: plane, steps: [], propertySelect: nil, isImplicitSearch: false)
        }
        let recursive: Bool
        switch current {
        case .slash:
            advance()
            if case .at? = current {
                // /Plane/@prop
                let p = try parseAtProperty()
                return PathExpr(plane: plane, steps: [], propertySelect: p, isImplicitSearch: false)
            }
            recursive = false
        case .doubleSlash:
            advance()
            recursive = true
        default:
            return PathExpr(plane: plane, steps: [], propertySelect: nil, isImplicitSearch: false)
        }
        let step = try parseNameOrWildcard(recursive: recursive)
        var steps = [step]
        let (more, propSel) = try parseMoreSteps()
        steps += more
        return PathExpr(plane: plane, steps: steps, propertySelect: propSel, isImplicitSearch: false)
    }

    // Parse additional /step or //step sequences after the first step
    private mutating func parseMoreSteps() throws -> ([PathStep], String?) {
        var steps: [PathStep] = []

        while !atEnd {
            switch current {
            case .slash:
                advance()
                if case .at? = current {
                    // /@prop - terminal property selector
                    let p = try parseAtProperty()
                    return (steps, p)
                } else if !atEnd {
                    let step = try parseNameOrWildcard(recursive: false)
                    steps.append(step)
                }
            case .doubleSlash:
                advance()
                let step = try parseNameOrWildcard(recursive: true)
                steps.append(step)
            default:
                return (steps, nil)
            }
        }
        return (steps, nil)
    }

    private mutating func parseNameOrWildcard(recursive: Bool) throws -> PathStep {
        switch current {
        case .asterisk:
            advance()
            let preds = try parsePredicates()
            return recursive ? .recursive(.wildcard, preds) : .direct(.wildcard, preds)
        case .identifier(let n), .quotedString(let n):
            advance()
            let preds = try parsePredicates()
            return recursive ? .recursive(.name(n), preds) : .direct(.name(n), preds)
        case .openBracket:
            // [ClassName] with no preceding name/wildcard - treat as wildcard + class predicate
            let preds = try parsePredicates()
            return recursive ? .recursive(.wildcard, preds) : .direct(.wildcard, preds)
        default:
            throw PathError.expectedName
        }
    }

    // Parse zero or more [predicate] blocks
    private mutating func parsePredicates() throws -> [Predicate] {
        var preds: [Predicate] = []
        while case .openBracket? = current {
            advance()
            let pred = try parsePredicate()
            preds.append(pred)
            guard case .closeBracket? = current else { throw PathError.expectedRBracket }
            advance()
        }
        return preds
    }

    private mutating func parsePredicate() throws -> Predicate {
        switch current {
        case .identifier(let fn) where fn == "contains":
            advance()
            guard case .openParen? = current else { throw PathError.expectedLParen }
            advance()
            guard case .at? = current else { throw PathError.expectedAt }
            advance()
            guard case .identifier(let attr)? = current else { throw PathError.expectedName }
            advance()
            guard case .comma? = current else { throw PathError.expectedComma }
            advance()
            let val = try parseStringVal()
            guard case .closeParen? = current else { throw PathError.expectedRParen }
            advance()
            switch attr {
            case "name":  return .nameContains(val)
            case "class": return .classContains(val)
            default:      throw PathError.invalidPredicate("contains() supports @name or @class")
            }

        case .at:
            advance()
            guard case .identifier(let attr)? = current else { throw PathError.expectedName }
            advance()
            switch attr {
            case "name":
                guard case .equals? = current else {
                    throw PathError.invalidPredicate("@name requires =")
                }
                advance()
                return .nameEquals(try parseStringVal())
            case "class":
                guard case .equals? = current else {
                    throw PathError.invalidPredicate("@class requires =")
                }
                advance()
                return .classEquals(try parseStringVal())
            case "id":
                guard case .equals? = current else {
                    throw PathError.invalidPredicate("@id requires =")
                }
                advance()
                guard case .hexNumber(let v)? = current else {
                    throw PathError.invalidPredicate("@id value must be a hex number, e.g. 0x100000300")
                }
                advance()
                return .idEquals(v)
            default:
                if case .equals? = current {
                    advance()
                    return .propertyEquals(attr, try parseStringVal())
                }
                return .propertyExists(attr)
            }

        case .identifier(let s):
            advance()
            if let n = Int(s) {
                guard n >= 1 else { throw PathError.invalidPredicate("position must be 1 or greater") }
                return .position(n)
            }
            // [ClassName] shorthand - bare name in brackets means class match
            return .classEquals(s)

        case .quotedString(let s):
            advance()
            // ["ClassName"] shorthand - quoted name in brackets means class match
            return .classEquals(s)

        default:
            throw PathError.invalidPredicate("expected @attr, contains(), or a class name")
        }
    }

    private mutating func parseStringVal() throws -> String {
        switch current {
        case .quotedString(let s): advance(); return s
        case .identifier(let s):   advance(); return s
        default: throw PathError.expectedStringValue
        }
    }
}

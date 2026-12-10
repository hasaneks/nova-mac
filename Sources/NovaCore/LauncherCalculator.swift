import Foundation

/// Launcher arithmetic: a small recursive-descent parser over `+ - * / ^ %`, parentheses, unary minus,
/// decimals with "." or "," and the constants pi and e. User text never reaches `NSExpression`.
public enum LauncherCalculator {
    static let maxLength = 200
    static let maxDepth = 48

    /// The value of `input` when it reads as a calculation; nil for plain numbers, words and malformed input.
    /// `locale` decides whether a lone "," or "." before three digits groups thousands.
    public static func evaluate(_ input: String, locale: Locale = .current) -> Double? {
        var text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("=") { text.removeFirst() }
        guard !text.isEmpty, text.count <= maxLength, let tokens = tokenize(text, locale: locale) else { return nil }
        // A lone number or constant is a search, not a calculation.
        guard tokens.contains(where: \.isOperator) else { return nil }
        var parser = Parser(tokens: tokens)
        guard let value = try? parser.parseExpression(), parser.atEnd, value.isFinite else { return nil }
        return value == 0 ? 0 : value // no "-0"
    }

    /// Plain digits with the locale's decimal separator and no grouping, so the copy pastes anywhere.
    /// The fraction keeps up to `significantDigits` significant digits; the integer part is never rounded.
    /// Very small and very large magnitudes use scientific notation, so "1 mm to km" never reads "0".
    public static func format(_ value: Double, locale: Locale, significantDigits: Int = 10) -> String {
        let magnitude = abs(value)
        let formatter = NumberFormatter()
        formatter.locale = locale
        formatter.usesGroupingSeparator = false
        formatter.usesSignificantDigits = true
        formatter.minimumSignificantDigits = 1
        if magnitude != 0 && (magnitude >= 1e15 || magnitude < 1e-4) {
            formatter.numberStyle = .scientific
            formatter.maximumSignificantDigits = significantDigits
        } else {
            formatter.numberStyle = .decimal
            let integerDigits = magnitude < 1 ? 0 : Int(log10(magnitude)) + 1
            formatter.maximumSignificantDigits = max(significantDigits, integerDigits)
        }
        return formatter.string(from: NSNumber(value: value)) ?? String(value)
    }

    // MARK: Tokens

    enum Token: Equatable {
        case number(Double)
        case plus, minus, times, divide, power, percent, open, close

        var isOperator: Bool {
            switch self {
            case .plus, .minus, .times, .divide, .power, .percent: true
            default: false
            }
        }
    }

    static func tokenize(_ text: String, locale: Locale) -> [Token]? {
        var tokens: [Token] = []
        let characters = Array(text.lowercased())
        var index = 0
        while index < characters.count {
            let character = characters[index]
            if character.isWhitespace { index += 1; continue }
            if character.isASCII && character.isNumber || ((character == "." || character == ",") && index + 1 < characters.count
                                                             && characters[index + 1].isASCII && characters[index + 1].isNumber) {
                var end = index
                while end < characters.count, characters[end].isASCII && characters[end].isNumber
                        || characters[end] == "." || characters[end] == "," {
                    end += 1
                }
                guard let value = number(String(characters[index..<end]), locale: locale) else { return nil }
                tokens.append(.number(value))
                index = end
                continue
            }
            if character.isLetter || character == "π" {
                var end = index
                while end < characters.count, characters[end].isLetter || characters[end] == "π" { end += 1 }
                switch String(characters[index..<end]) {
                case "pi", "π": tokens.append(.number(Double.pi))
                case "e": tokens.append(.number(M_E))
                case "x": tokens.append(.times) // "3 x 4"
                default: return nil
                }
                index = end
                continue
            }
            switch character {
            case "+": tokens.append(.plus)
            case "-", "−", "–": tokens.append(.minus)
            case "*", "×", "·": tokens.append(.times)
            case "/", "÷": tokens.append(.divide)
            case "^": tokens.append(.power)
            case "%": tokens.append(.percent)
            case "(", "[": tokens.append(.open)
            case ")", "]": tokens.append(.close)
            default: return nil
            }
            index += 1
        }
        return tokens
    }

    /// "1.5", "1,5", "1.000,5", "1,000.5" and "1.000.000": with both separators the last one is the decimal
    /// mark; a separator that repeats groups thousands. A single separator groups thousands only when it is
    /// the locale's grouping mark and exactly three digits follow ("1,000" in en_US, "1.000" in tr_TR);
    /// otherwise it is the decimal mark ("2,5" reads 2.5 everywhere).
    static func number(_ raw: String, locale: Locale) -> Double? {
        let dots = raw.filter { $0 == "." }.count
        let commas = raw.filter { $0 == "," }.count
        var normalized = raw
        if dots > 0 && commas > 0 {
            let decimal: Character = raw.lastIndex(of: ".")! > raw.lastIndex(of: ",")! ? "." : ","
            let grouping: Character = decimal == "." ? "," : "."
            guard raw.filter({ $0 == decimal }).count == 1 else { return nil }
            normalized = raw.replacingOccurrences(of: String(grouping), with: "").replacingOccurrences(of: ",", with: ".")
        } else if dots > 1 || commas > 1 {
            let grouping = dots > 1 ? "." : ","
            let groups = raw.components(separatedBy: grouping)
            guard groups.dropFirst().allSatisfy({ $0.count == 3 }), !(groups.first ?? "").isEmpty else { return nil }
            normalized = groups.joined()
        } else if let separator = raw.first(where: { $0 == "." || $0 == "," }), String(separator) == locale.groupingSeparator,
                  case let parts = raw.split(separator: separator, omittingEmptySubsequences: false),
                  parts.count == 2, (1...3).contains(parts[0].count), parts[1].count == 3 {
            normalized = parts.joined()
        } else {
            normalized = raw.replacingOccurrences(of: ",", with: ".")
        }
        guard !normalized.hasSuffix("."), let value = Double(normalized), value.isFinite else { return nil }
        return value
    }

    // MARK: Grammar
    //   expression := term (("+" | "-") term)*                — "a + b%" is a + a·b/100, "a - b%" alike
    //   term       := unary (("*" | "/" | "%") unary)*      — "%" followed by an operand is the remainder
    //   unary      := ("-" | "+") unary | power
    //   power      := postfix ("^" unary)?                    — right-associative, -2^2 = -4
    //   postfix    := primary "%"*                            — any other "%" is percent: b% = b/100
    //   primary    := number | "(" expression ")"

    struct ParseError: Error {}

    /// A parsed operand; `isPercent` when it is a single operand ending in a postfix "%".
    struct Operand {
        var value: Double
        var isPercent = false
    }

    struct Parser {
        let tokens: [Token]
        var position = 0
        var depth = 0
        var atEnd: Bool { position == tokens.count }
        private var current: Token? { position < tokens.count ? tokens[position] : nil }

        init(tokens: [Token]) { self.tokens = tokens }

        mutating func parseExpression() throws -> Double {
            depth += 1
            defer { depth -= 1 }
            guard depth <= LauncherCalculator.maxDepth else { throw ParseError() }
            var value = try parseTerm().value
            while let token = current, token == .plus || token == .minus {
                position += 1
                let rhs = try parseTerm()
                // A bare percentage scales the running total: "80 + 15%" is 92.
                let amount = rhs.isPercent ? value * rhs.value : rhs.value
                value = token == .plus ? value + amount : value - amount
            }
            return value
        }

        private mutating func parseTerm() throws -> Operand {
            var operand = try parseUnary()
            while let token = current {
                switch token {
                case .times:
                    position += 1
                    operand = Operand(value: operand.value * (try parseUnary().value))
                case .divide:
                    position += 1
                    let rhs = try parseUnary().value
                    guard rhs != 0 else { throw ParseError() }
                    operand = Operand(value: operand.value / rhs)
                case .percent where startsOperand(at: position + 1):
                    position += 1
                    let rhs = try parseUnary().value
                    guard rhs != 0 else { throw ParseError() }
                    operand = Operand(value: operand.value.truncatingRemainder(dividingBy: rhs))
                default:
                    return operand
                }
            }
            return operand
        }

        private mutating func parseUnary() throws -> Operand {
            depth += 1
            defer { depth -= 1 }
            guard depth <= LauncherCalculator.maxDepth else { throw ParseError() }
            switch current {
            case .minus:
                position += 1
                var operand = try parseUnary()
                operand.value.negate()
                return operand
            case .plus: position += 1; return try parseUnary()
            default: return try parsePower()
            }
        }

        private mutating func parsePower() throws -> Operand {
            let base = try parsePostfix()
            guard current == .power else { return base }
            position += 1
            let exponent = try parseUnary().value
            let value = pow(base.value, exponent)
            guard value.isFinite else { throw ParseError() }
            return Operand(value: value)
        }

        private mutating func parsePostfix() throws -> Operand {
            var operand = Operand(value: try parsePrimary())
            while current == .percent, !startsOperand(at: position + 1) {
                position += 1
                operand.value /= 100
                operand.isPercent = true
            }
            return operand
        }

        private mutating func parsePrimary() throws -> Double {
            switch current {
            case .number(let value):
                position += 1
                return value
            case .open:
                position += 1
                let value = try parseExpression()
                guard current == .close else { throw ParseError() }
                position += 1
                return value
            default:
                throw ParseError()
            }
        }

        /// Whether the token at `index` can begin an operand (so a preceding "%" is binary).
        private func startsOperand(at index: Int) -> Bool {
            guard index < tokens.count else { return false }
            switch tokens[index] {
            case .number, .open: return true
            default: return false
            }
        }
    }
}

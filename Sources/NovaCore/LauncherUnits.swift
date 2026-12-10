import Foundation

/// One parsed "5 km to mi" request and its converted value.
public struct LauncherConversion: Equatable {
    public let value: Double
    public let from: Dimension
    public let to: Dimension
    public let result: Double
}

/// Launcher unit conversion through `Measurement`/`Dimension`: length, mass, temperature, volume, speed,
/// time and data size, with English and Turkish unit names ("5 km to mi", "100 f c", "3 saat dakika").
public enum LauncherUnits {
    /// `locale` decides whether a lone "," or "." before three digits groups thousands.
    public static func parse(_ input: String, locale: Locale = .current) -> LauncherConversion? {
        guard input.count <= 120 else { return nil }
        var text = input
        for arrow in ["→", "->", "=>"] { text = text.replacingOccurrences(of: arrow, with: " to ") }
        text = text.replacingOccurrences(of: "?", with: " ")
        // Turkish case endings after an apostrophe: "km'den mil'e".
        text = text.replacingOccurrences(of: "['’]\\p{L}+", with: "", options: .regularExpression)
        text = text.trimmingCharacters(in: .whitespaces)

        guard let (value, rest) = leadingNumber(text, locale: locale) else { return nil }
        // Symbols keep their case ("Mb" bits, "MB" bytes); names and connectors match folded.
        var raw = rest.split(whereSeparator: \.isWhitespace).map(String.init)
        while let last = raw.last, trailingWords.contains(LauncherRanking.fold(last)) { raw.removeLast() }
        let folded = raw.map(LauncherRanking.fold)
        guard raw.count >= 2 else { return nil }

        func unit(_ range: Range<Int>) -> Dimension? {
            let table = UnitTable.shared
            return table.caseSensitive[raw[range].joined(separator: " ")] ?? table.units[folded[range].joined(separator: " ")]
        }
        func convert(_ fromRange: Range<Int>, _ toRange: Range<Int>) -> LauncherConversion? {
            guard !fromRange.isEmpty, !toRange.isEmpty, let from = unit(fromRange), let to = unit(toRange),
                  family(from) != nil, family(from) == family(to) else { return nil }
            let result = to.converter.value(fromBaseUnitValue: from.converter.baseUnitValue(fromValue: value))
            guard result.isFinite else { return nil }
            return LauncherConversion(value: value, from: from, to: to, result: result)
        }
        // "5 km to mi" first, then "5 km mi" ("in" alone is also the inch).
        for index in 1..<raw.count where connectors.contains(folded[index]) {
            if let conversion = convert(0..<index, (index + 1)..<raw.count) { return conversion }
        }
        for index in 1..<raw.count {
            if let conversion = convert(0..<index, index..<raw.count) { return conversion }
        }
        return nil
    }

    /// A short symbol for display; Turkish uses "sa", "dk", "sn", "gün".
    public static func symbol(for unit: Dimension, language: String) -> String {
        let turkish = language.hasPrefix("tr")
        switch unit {
        case UnitDuration.hours: return turkish ? "sa" : "h"
        case UnitDuration.minutes: return turkish ? "dk" : "min"
        case UnitDuration.seconds: return turkish ? "sn" : "s"
        case UnitTable.shared.day: return turkish ? "gün" : "d"
        case UnitTable.shared.week: return turkish ? "hf" : "wk"
        default: return unit.symbol
        }
    }

    /// `is` rather than the dynamic type: Foundation's own units may be private subclasses.
    static func family(_ unit: Dimension) -> Int? {
        switch unit {
        case is UnitLength: 0
        case is UnitMass: 1
        case is UnitTemperature: 2
        case is UnitVolume: 3
        case is UnitSpeed: 4
        case is UnitDuration: 5
        case is UnitInformationStorage: 6
        default: nil
        }
    }

    static let connectors: Set<String> = ["to", "in", "into", "as", "=", ">", "kac", "olarak", "cinsinden"]
    static let trailingWords: Set<String> = ["eder", "yapar", "olur", "="]

    /// The number at the start ("5", "-3,5", "1.000") and the text after it ("km to mi", or "km" glued as "5km").
    static func leadingNumber(_ text: String, locale: Locale) -> (Double, String)? {
        var characters = Substring(text)
        var sign = 1.0
        if let first = characters.first, first == "-" || first == "−" { sign = -1; characters = characters.dropFirst() }
        let digits = characters.prefix { $0.isASCII && ($0.isNumber || $0 == "." || $0 == ",") }
        guard !digits.isEmpty, let value = LauncherCalculator.number(String(digits), locale: locale) else { return nil }
        return (sign * value, String(characters.dropFirst(digits.count)).trimmingCharacters(in: .whitespaces))
    }

    /// Folded unit names. A class box keeps the non-`Sendable` Foundation units behind one immutable table.
    final class UnitTable: @unchecked Sendable {
        static let shared = UnitTable()
        let day = UnitDuration(symbol: "d", converter: UnitConverterLinear(coefficient: 86_400))
        let week = UnitDuration(symbol: "wk", converter: UnitConverterLinear(coefficient: 604_800))
        /// The imperial long ton, 2240 lb.
        let longTon = UnitMass(symbol: "long tn", converter: UnitConverterLinear(coefficient: 1016.0469088))
        /// Folded names, the fallback.
        let units: [String: Dimension]
        /// Exact-case symbols, looked up first.
        let caseSensitive: [String: Dimension]

        private init() {
            var table: [String: Dimension] = [:]
            func add(_ unit: Dimension, _ names: String...) { for name in names { table[name] = unit } }
            // Length
            add(UnitLength.meters, "m", "meter", "meters", "metre", "metres")
            add(UnitLength.kilometers, "km", "kilometer", "kilometers", "kilometre", "kilometres")
            add(UnitLength.centimeters, "cm", "centimeter", "centimeters", "centimetre", "santimetre", "santim")
            add(UnitLength.millimeters, "mm", "millimeter", "millimeters", "millimetre", "milimetre")
            add(UnitLength.micrometers, "um", "micrometer", "mikrometre", "mikron")
            add(UnitLength.miles, "mi", "mile", "miles", "mil")
            add(UnitLength.yards, "yd", "yard", "yards", "yarda")
            add(UnitLength.feet, "ft", "foot", "feet", "fit", "ayak")
            add(UnitLength.inches, "in", "inch", "inches", "inc", "\"")
            add(UnitLength.nauticalMiles, "nmi", "nautical mile", "nautical miles", "deniz mili")
            // Mass
            add(UnitMass.grams, "g", "gr", "gram", "grams", "gramme")
            add(UnitMass.kilograms, "kg", "kilogram", "kilograms", "kilo", "kilos")
            add(UnitMass.milligrams, "mg", "milligram", "milligrams", "miligram")
            add(UnitMass.pounds, "lb", "lbs", "pound", "pounds", "libre", "paund")
            add(UnitMass.ounces, "oz", "ounce", "ounces", "ons")
            add(UnitMass.metricTons, "t", "ton", "tons", "tonne", "tonnes", "metric ton", "metric tons")
            add(UnitMass.shortTons, "short ton", "short tons", "us ton", "us tons")
            add(longTon, "long ton", "long tons", "uk ton", "uk tons")
            add(UnitMass.stones, "st", "stone", "stones")
            // Temperature
            add(UnitTemperature.celsius, "c", "°c", "celsius", "santigrat", "santigrad", "derece")
            add(UnitTemperature.fahrenheit, "f", "°f", "fahrenheit", "fahrenhayt")
            add(UnitTemperature.kelvin, "k", "kelvin")
            // Volume
            add(UnitVolume.liters, "l", "lt", "liter", "liters", "litre", "litres")
            add(UnitVolume.milliliters, "ml", "milliliter", "milliliters", "millilitre", "mililitre")
            add(UnitVolume.centiliters, "cl", "centiliter", "santilitre")
            add(UnitVolume.deciliters, "dl", "deciliter", "desilitre")
            add(UnitVolume.cubicMeters, "m3", "m³", "cubic meter", "cubic meters", "metrekup", "metre kup")
            add(UnitVolume.gallons, "gal", "gallon", "gallons", "galon")
            add(UnitVolume.quarts, "qt", "quart", "quarts")
            add(UnitVolume.pints, "pt", "pint", "pints")
            add(UnitVolume.cups, "cup", "cups", "su bardagi")
            add(UnitVolume.fluidOunces, "fl oz", "floz", "fluid ounce", "fluid ounces")
            add(UnitVolume.tablespoons, "tbsp", "tablespoon", "tablespoons", "yemek kasigi")
            add(UnitVolume.teaspoons, "tsp", "teaspoon", "teaspoons", "cay kasigi")
            // Speed
            add(UnitSpeed.kilometersPerHour, "km/h", "kmh", "kph", "km/sa", "kilometre/saat", "kilometers per hour")
            add(UnitSpeed.milesPerHour, "mph", "mi/h", "miles per hour", "mil/saat")
            add(UnitSpeed.metersPerSecond, "m/s", "mps", "meters per second", "metre/saniye")
            add(UnitSpeed.knots, "kn", "kt", "knot", "knots", "deniz mili/saat", "dugum")
            // Time
            add(UnitDuration.milliseconds, "ms", "millisecond", "milliseconds", "milisaniye")
            add(UnitDuration.seconds, "s", "sec", "secs", "second", "seconds", "saniye", "sn")
            add(UnitDuration.minutes, "min", "mins", "minute", "minutes", "dakika", "dk")
            add(UnitDuration.hours, "h", "hr", "hrs", "hour", "hours", "saat", "sa")
            add(day, "d", "day", "days", "gun")
            add(week, "w", "wk", "week", "weeks", "hafta")
            // Data size (kB = 1000 B, KiB = 1024 B)
            add(UnitInformationStorage.bits, "bit", "bits")
            add(UnitInformationStorage.bytes, "b", "byte", "bytes", "bayt")
            add(UnitInformationStorage.kilobytes, "kb", "kilobyte", "kilobytes", "kilobayt")
            add(UnitInformationStorage.megabytes, "mb", "megabyte", "megabytes", "megabayt")
            add(UnitInformationStorage.gigabytes, "gb", "gigabyte", "gigabytes", "gigabayt")
            add(UnitInformationStorage.terabytes, "tb", "terabyte", "terabytes", "terabayt")
            add(UnitInformationStorage.petabytes, "pb", "petabyte", "petabytes")
            add(UnitInformationStorage.kibibytes, "kib", "kibibyte")
            add(UnitInformationStorage.mebibytes, "mib", "mebibyte")
            add(UnitInformationStorage.gibibytes, "gib", "gibibyte")
            add(UnitInformationStorage.tebibytes, "tib", "tebibyte")
            add(UnitInformationStorage.kilobits, "kbit", "kilobit", "kilobits")
            add(UnitInformationStorage.megabits, "mbit", "megabit", "megabits")
            add(UnitInformationStorage.gigabits, "gbit", "gigabit", "gigabits")
            units = table

            // Data symbols where case carries the meaning: lower-case "b" is the bit, upper-case "B" the byte.
            var symbols: [String: Dimension] = [:]
            func symbol(_ unit: Dimension, _ names: String...) { for name in names { symbols[name] = unit } }
            symbol(UnitInformationStorage.bits, "b")
            symbol(UnitInformationStorage.bytes, "B")
            symbol(UnitInformationStorage.kilobits, "Kb")
            symbol(UnitInformationStorage.kilobytes, "KB", "kB")
            symbol(UnitInformationStorage.megabits, "Mb")
            symbol(UnitInformationStorage.megabytes, "MB")
            symbol(UnitInformationStorage.gigabits, "Gb")
            symbol(UnitInformationStorage.gigabytes, "GB")
            symbol(UnitInformationStorage.terabits, "Tb")
            symbol(UnitInformationStorage.terabytes, "TB")
            symbol(UnitInformationStorage.petabits, "Pb")
            symbol(UnitInformationStorage.petabytes, "PB")
            caseSensitive = symbols
        }
    }
}

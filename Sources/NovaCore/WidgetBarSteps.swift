import Foundation

/// Redraw dates for a widget bar that follows a clock. A self-animating `ProgressView(timerInterval:)`
/// keeps the widget host drawing every frame for as long as the bar is on screen; a fixed bar redrawn at
/// these dates costs one render per step.
public enum WidgetBarSteps {
    /// Dates after `now` up to and including `end`, `step` seconds apart, never more than `limit`:
    /// the step widens rather than the bar stopping short of its end.
    public static func dates(from now: Date, to end: Date, every step: TimeInterval, limit: Int) -> [Date] {
        let span = end.timeIntervalSince(now)
        guard span > 0, step > 0, limit > 0 else { return [] }
        let count = min(limit, max(1, Int((span / step).rounded(.up))))
        let stride = span / Double(count)
        return (1...count).map { $0 == count ? end : now.addingTimeInterval(Double($0) * stride) }
    }

    /// One ascending timeline without repeats (entries closer than a second are the same redraw).
    public static func merged(_ groups: [Date]...) -> [Date] {
        groups.flatMap { $0 }.sorted().reduce(into: [Date]()) { result, date in
            if let last = result.last, date.timeIntervalSince(last) < 1 { return }
            result.append(date)
        }
    }
}

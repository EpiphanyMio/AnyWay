import Foundation

struct RouteOptions: Equatable {
    var name = L("我的路线")
    var speed = "5"
    var jitter = "15"
    var passes = "2"
    var variation = "2"
    var dynamic = false
    var dynamicMode = DynamicSpeedMode.automatic
    var preset = DynamicSpeedPreset.standard
    var interval = "0.8"
    var lowMinutes = "10"
    var lowSeconds = "0"
    var duration = "25"
    var editorMode = 0

    var planDraft: DynamicSpeedDraft {
        DynamicSpeedDraft(mode: dynamicMode, preset: preset, intervalKilometers: interval,
                          lowPaceMinutes: lowMinutes, lowPaceSeconds: lowSeconds, recoverySeconds: duration)
    }

    mutating func apply(_ draft: RouteDraft) {
        name = draft.name
        speed = draft.speed
        jitter = draft.jitter
        passes = draft.passes
        variation = draft.pathVariation
        dynamic = draft.dynamicSpeed
        editorMode = draft.editorMode
        if let plan = draft.dynamicSpeedDraft {
            dynamicMode = plan.mode
            preset = plan.preset
            interval = plan.intervalKilometers
            lowMinutes = plan.lowPaceMinutes
            lowSeconds = plan.lowPaceSeconds
            duration = plan.recoverySeconds
        }
    }

    mutating func apply(_ config: RouteConfiguration) {
        name = config.name
        speed = String(config.speedMetersPerSecond)
        jitter = String(config.jitterPercent)
        passes = String(config.passes)
        variation = String(config.pathVariationMeters)
        dynamic = config.dynamicSpeed
        let plan = config.dynamicSpeedPlan
        dynamicMode = plan.mode
        preset = plan.preset
        interval = String(plan.intervalKilometers)
        lowMinutes = String(plan.lowPaceSeconds / 60)
        lowSeconds = String(plan.lowPaceSeconds % 60)
        duration = String(plan.recoverySeconds)
    }

    func configuration(point: Coordinate, route: [Coordinate], forRun: Bool) throws -> RouteConfiguration {
        guard let speed = Self.decimal(speed), let jitter = Self.decimal(jitter),
              let passes = Int(passes), let variation = Self.decimal(variation) else {
            throw ConfigurationError.invalidSettings
        }
        return try RouteConfiguration(name: forRun ? L("路线") : name, point: point, route: route,
                                      speedMetersPerSecond: speed, jitterPercent: jitter, passes: passes,
                                      pathVariationMeters: variation, dynamicSpeed: dynamic,
                                      dynamicSpeedPlan: try plan())
    }

    private func plan() throws -> DynamicSpeedPlan {
        let minutes = Int(lowMinutes)
        let seconds = Int(lowSeconds)
        let kilometers = Self.decimal(interval)
        let duration = Self.decimal(duration)
        let lowPace = Self.paceSeconds(minutes: minutes, seconds: seconds)
        if dynamic && dynamicMode == .custom &&
            (lowPace == nil || !(0...59).contains(seconds ?? -1) || kilometers == nil || duration == nil) {
            throw ConfigurationError.invalidDynamicSpeed
        }
        return DynamicSpeedPlan(mode: dynamicMode, preset: preset,
                                intervalKilometers: kilometers ?? DynamicSpeedPlan.standard.intervalKilometers,
                                lowPaceSeconds: lowPace ?? DynamicSpeedPlan.standard.lowPaceSeconds,
                                recoverySeconds: duration ?? DynamicSpeedPlan.standard.recoverySeconds)
    }

    private static func paceSeconds(minutes: Int?, seconds: Int?) -> Int? {
        guard let minutes, let seconds, (-59...59).contains(seconds) else { return nil }
        let (minuteSeconds, minutesOverflowed) = minutes.multipliedReportingOverflow(by: 60)
        let (total, sumOverflowed) = minuteSeconds.addingReportingOverflow(seconds)
        return minutesOverflowed || sumOverflowed ? nil : total
    }

    static func decimal(_ text: String) -> Double? {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return Double(value) ?? Double(value.replacingOccurrences(of: ",", with: "."))
    }
}

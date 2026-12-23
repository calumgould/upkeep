import Foundation

enum ReportText {
    static func checkName(_ name: String) -> String {
        if let match = name.wholeMatch(of: /live Expo SDK ([0-9]+) compatibility/) {
            return "Expo SDK \(match.1) (live)"
        }

        return switch name {
        case "immutable install": "Install locked versions"
        case "refresh": "Indirect updates"
        case "resolver": "Dependency resolution"
        case "check": "Project checks"
        case "spelling": "Spelling"
        case "typecheck": "Type check"
        case "lint": "Lint"
        case "format:check": "Formatting"
        case "test": "Tests"
        case "test coverage": "Test coverage"
        case "db:check": "Database check"
        case "offline Expo compatibility": "Expo (offline)"
        case "build": "Build"
        default: name
        }
    }

    static func warning(_ fingerprint: String) -> String? {
        if fingerprint.wholeMatch(of: /YN[0-9]{4}/) != nil { return fingerprint }

        guard let match = fingerprint.wholeMatch(of: /(?:(.+):)?(YN[0-9]{4}|warning):[a-f0-9]{64}/) else {
            return nil
        }

        let code = String(match.2)

        guard let name = match.1 else { return code }

        let check = checkName(String(name))

        guard check != name else { return code == "warning" ? nil : code }

        return code == "warning" ? check : "\(check): \(code)"
    }

    static func deferral(_ reason: String) -> String {
        switch reason {
        case "Protected pin or platform dependency": "This is a protected version or a platform dependency."
        case "A release in this group is under 24 hours old": "A release in this group is less than 24 hours old."
        case "Already proposed in a recent quarter": "The runner proposed this update in a recent quarter."
        default: reason
        }
    }

    static func knownReason(_ reason: String) -> Bool {
        if let match = reason.wholeMatch(of: /(Baseline|Update) failed: (.+)\./) {
            return match.2.components(separatedBy: ", ").allSatisfy { checkName($0) != $0 }
        }

        if reason.hasPrefix("Check the security refresh for these transitive packages: ") {
            return reason.wholeMatch(
                of: /Check the security refresh for these transitive packages: [A-Za-z0-9@.,_\-\/ ]+\./
            ) != nil
        }

        return reviewReason(reason) != reason
    }

    static func reviewReason(_ reason: String) -> String {
        switch reason {
        case "Update failed: test.":
            return "The tests failed with the proposed changes."
        case "Baseline failed: test.":
            return "The baseline tests failed."
        case "Update failed: check.":
            return "The proposed changes failed the project checks."
        case "The automated suite is missing, incomplete or changed.":
            return "The automated tests are missing, incomplete or different."
        case "Check the dependency or build warnings.":
            return "Check the warnings in the proposal. The report doesn’t include the full messages."
        case "Check the affected flows on an iOS device.":
            return "Test the affected features on an iOS device."
        case "Check runtime behaviour beyond the local suite.":
            return "Check app behaviour the local tests don’t cover."
        case "Check the affected development tools outside the automated suite.":
            return "Check the affected development tools outside the automated tests."
        case "Check breaking changes outside the tested lint and formatting tools.":
            return "Check for breaking changes outside the tested lint and formatting tools."
        case "Check the baseline tests and unresolved security findings.":
            return "Review the baseline tests and unresolved security findings."
        case "Check the affected authentication, deployment, storage or native dependencies.":
            return "Review changes to authentication, deployment, storage or native dependencies."
        case "Independent review flagged coverage.":
            return "The independent review raised a concern about test coverage."
        case "Independent review flagged compatibility.":
            return "The independent review raised a compatibility concern."
        case "Independent review flagged security.":
            return "The independent review raised a security concern."
        case "Independent review flagged validation.":
            return "The independent review raised a concern about the checks."
        case "Independent review flagged uncertain.":
            return "The independent review was inconclusive."
        default: break
        }

        if let match = reason.wholeMatch(
            of: /Additional checks flagged (coverage|compatibility|security|validation|uncertain)\./
        ) {
            return match.1 == "uncertain"
                ? "The additional review was inconclusive." : "The additional review flagged \(match.1)."
        }

        if let match = reason.wholeMatch(of: /(Baseline|Update) failed: (.+)\./) {
            let stage = match.1 == "Baseline" ? "Baseline" : "Proposal"
            let checks = match.2.components(separatedBy: ", ").map(checkName)
            return "\(stage) checks failed: \(checks.joined(separator: ", "))."
        }

        if let match = reason.wholeMatch(of: /Check the security refresh for these transitive packages: (.+)\./) {
            return "Check the attempted security updates for these indirect dependencies: \(match.1)."
        }

        let findings = /([0-9]+) high, critical, new or directly affected security findings need review\./

        if let match = reason.wholeMatch(of: findings) {
            let noun = match.1 == "1" ? "finding" : "findings"
            return """
                Review \(match.1) security \(noun). Each is new, rated high or critical, \
                or directly affected by the changes.
                """
        }

        return reason
    }
}

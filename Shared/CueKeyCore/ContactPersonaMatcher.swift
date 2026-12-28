import Foundation

public struct ContactMatchResult: Equatable, Sendable {
    public let detectedName: String?
    public let matchedPersona: PersonaProfile?

    public init(detectedName: String?, matchedPersona: PersonaProfile?) {
        self.detectedName = detectedName
        self.matchedPersona = matchedPersona
    }
}

public enum OcrContactBindingAction: String, Sendable {
    case noContactDetected
    case keepMatched
    case switchToMatched
    case unbindToGeneric
    case keepGenericUnmatched
}

public struct OcrContactBindingResolution: Equatable, Sendable {
    public let action: OcrContactBindingAction
    public let detectedName: String?
    public let targetPersona: PersonaProfile
    public let previousPersonaName: String?
    public let allowFactMemoryWrite: Bool
}

public enum ContactPersonaMatcher {
    public static func matchesPersona(detectedContactName: String?, persona: PersonaProfile) -> Bool {
        guard !persona.isGeneric else { return false }
        let raw = (detectedContactName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return false }
        let normDetected = normalizeCore(raw)
        guard !normDetected.isEmpty else { return false }

        if normalizeFull(persona.name) == normDetected || normalizeCore(persona.name) == normDetected {
            return true
        }
        if normDetected.count >= 2 {
            let core = normalizeCore(persona.name)
            if core.count >= 2 && (core.contains(normDetected) || normDetected.contains(core)) {
                return true
            }
        }
        return false
    }

    public static func match(detectedContactName: String?, personas: [PersonaProfile]) -> ContactMatchResult {
        let raw = (detectedContactName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return ContactMatchResult(detectedName: nil, matchedPersona: nil) }

        let realPersonas = personas.filter { !$0.isGeneric }
        guard !realPersonas.isEmpty else { return ContactMatchResult(detectedName: raw, matchedPersona: nil) }

        let normDetected = normalizeCore(raw)
        guard !normDetected.isEmpty else { return ContactMatchResult(detectedName: raw, matchedPersona: nil) }

        if let exact = realPersonas.first(where: { normalizeFull($0.name) == normDetected || normalizeCore($0.name) == normDetected }) {
            return ContactMatchResult(detectedName: raw, matchedPersona: exact)
        }
        if normDetected.count >= 2 {
            if let partial = realPersonas.first(where: {
                let core = normalizeCore($0.name)
                return core.count >= 2 && (core.contains(normDetected) || normDetected.contains(core))
            }) {
                return ContactMatchResult(detectedName: raw, matchedPersona: partial)
            }
        }
        return ContactMatchResult(detectedName: raw, matchedPersona: nil)
    }

    public static func resolveOcrContactBinding(
        detectedContactName: String?,
        currentPersona: PersonaProfile,
        personas: [PersonaProfile]
    ) -> OcrContactBindingResolution {
        let matchResult = match(detectedContactName: detectedContactName, personas: personas)
        guard let detected = matchResult.detectedName, !detected.isEmpty else {
            return OcrContactBindingResolution(
                action: .noContactDetected,
                detectedName: nil,
                targetPersona: currentPersona,
                previousPersonaName: nil,
                allowFactMemoryWrite: !currentPersona.isGeneric
            )
        }

        if let matched = matchResult.matchedPersona {
            let action: OcrContactBindingAction = (!currentPersona.isGeneric && currentPersona.id == matched.id)
                ? .keepMatched
                : .switchToMatched
            return OcrContactBindingResolution(
                action: action,
                detectedName: detected,
                targetPersona: matched,
                previousPersonaName: action == .switchToMatched ? currentPersona.name : nil,
                allowFactMemoryWrite: true
            )
        }

        if !currentPersona.isGeneric {
            return OcrContactBindingResolution(
                action: .unbindToGeneric,
                detectedName: detected,
                targetPersona: .generic,
                previousPersonaName: currentPersona.name,
                allowFactMemoryWrite: false
            )
        } else {
            return OcrContactBindingResolution(
                action: .keepGenericUnmatched,
                detectedName: detected,
                targetPersona: .generic,
                previousPersonaName: nil,
                allowFactMemoryWrite: false
            )
        }
    }

    public static func canWriteFactsToPersona(
        activePersona: PersonaProfile,
        lastDetectedContactName: String?
    ) -> Bool {
        guard !activePersona.isGeneric else { return false }
        let detected = (lastDetectedContactName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if detected.isEmpty { return true }
        return matchesPersona(detectedContactName: detected, persona: activePersona)
    }

    private static func normalizeCore(_ name: String) -> String {
        let noParens = name.replacingOccurrences(of: "[（(][^）)]*[）)]", with: "", options: .regularExpression)
        return noParens.replacingOccurrences(of: "\\s+", with: "", options: .regularExpression).lowercased()
    }

    private static func normalizeFull(_ name: String) -> String {
        name.replacingOccurrences(of: "\\s+", with: "", options: .regularExpression).lowercased()
    }
}

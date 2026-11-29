struct ApplicationToggleDecisionPolicy {
    func decision(isTargetFrontmost: Bool, hasApplicationWindow: Bool) -> ApplicationToggleDecision {
        isTargetFrontmost && hasApplicationWindow ? .hide : .systemEquivalentActivate
    }
}

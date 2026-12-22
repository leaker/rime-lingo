/// What happens to the process of the local translation model when the input method starts or
/// the settings change. Using translation loads the model whatever is decided here, and it
/// stays loaded until one of these decisions, `stopsAfterTranslating` or the user ends it.
public enum TranslationModelUpkeep: Sendable, Equatable {
    /// Made ready ahead of the first translation.
    case load
    /// Its memory is given back.
    case stop
    /// Nothing is started for its own sake, and what runs may go on.
    case leave

    /// `previous` is nil when the input method starts. `isTranslating`: the live mode is on, or
    /// a translation is on screen or on its way.
    public static func decide(
        previous: RimeLingoFeatures?, current: RimeLingoFeatures, isRunning: Bool, isTranslating: Bool
    ) -> Self {
        let isWanted = isWantedAhead(current)
        guard let previous else { return isWanted ? .load : .leave }
        if current.translationModel != previous.translationModel {
            // One that was in use is replaced by one that is as ready.
            return isWanted || isRunning || isTranslating ? .load : .leave
        }
        let wasWanted = isWantedAhead(previous)
        if isWanted { return wasWanted ? .leave : .load }
        let translationWasTurnedOff = previous.liveTranslation && !current.liveTranslation
        return (wasWanted || translationWasTurnedOff) && !isTranslating ? .stop : .leave
    }

    /// Whether the model is ended once nothing is translated any more: the live mode is off, and
    /// no selection preview or action with a translation is open.
    public static func stopsAfterTranslating(_ features: RimeLingoFeatures) -> Bool {
        !isWantedAhead(features)
    }

    /// Whoever turned translation off needs no model, whenever it would be started otherwise.
    private static func isWantedAhead(_ features: RimeLingoFeatures) -> Bool {
        features.liveTranslation && !features.startsTranslationModelOnDemand
    }
}

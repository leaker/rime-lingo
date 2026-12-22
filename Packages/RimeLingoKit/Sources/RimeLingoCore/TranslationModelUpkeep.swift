/// What happens to the process of the local translation model when the input method starts or
/// the settings change. Using translation loads the model whatever is decided here.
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
        let onDemand = current.startsTranslationModelOnDemand
        guard let previous else { return onDemand ? .leave : .load }
        if current.translationModel != previous.translationModel {
            // One that was in use is replaced by one that is as ready.
            return !onDemand || isRunning || isTranslating ? .load : .leave
        }
        if onDemand {
            let wasTurnedOn = !previous.startsTranslationModelOnDemand
            let translationWasTurnedOff = previous.liveTranslation && !current.liveTranslation
            return (wasTurnedOn || translationWasTurnedOff) && !isTranslating ? .stop : .leave
        }
        let staysFromNowOn = previous.unloadsIdleTranslationModel && !current.unloadsIdleTranslationModel
        return previous.startsTranslationModelOnDemand || staysFromNowOn ? .load : .leave
    }
}

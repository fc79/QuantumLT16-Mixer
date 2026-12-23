// What the panel says about each state.

import DaemonLink
import Foundation
import OutputModel
import UCNetCore

extension OutputModel {
    var statusText: String {
        switch status {
        case .searching: String(localized: "Collegamento in corso…")
        case .cardNotConnected: String(localized: "Scheda non collegata")
        case .serviceMissing: String(localized: "Manca Universal Control")
        case .serviceNotResponding: String(localized: "Il servizio PreSonus non risponde")
        case .unsupported: String(localized: "Versione non riconosciuta")
        case .connected:
            if !isMixerOn {
                isMono ? String(localized: "Uscita: attiva in mono, mixer spento") : String(localized: "Uscita: attiva, mixer spento")
            } else if isMuted {
                String(localized: "Uscita: in muto")
            } else {
                isMono ? String(localized: "Uscita: attiva in mono") : String(localized: "Uscita: attiva")
            }
        }
    }

    /// What to do about it; nil when there is nothing to do.
    var statusHelp: String? {
        switch status {
        case .searching, .connected: nil
        case .cardNotConnected:
            String(localized: "Controlla il cavo USB e che la scheda sia accesa. Il pannello si ricollega da solo.")
        case .serviceMissing:
            String(localized: "Installalo dal sito PreSonus: l'app usa il suo servizio per parlare con la scheda.")
        case .serviceNotResponding:
            String(localized: "Senza il servizio l'app non può parlare con la scheda. Riprova; se non basta, riavvia il Mac.")
        case .unsupported:
            String(localized: "Il servizio PreSonus risponde in un modo che l'app non conosce, forse dopo un aggiornamento. Per sicurezza l'app non invia comandi.")
        }
    }

    var failureText: String? {
        switch failure {
        case nil: nil
        case .mute: isMuted ? String(localized: "Il muto è rimasto acceso.") : String(localized: "Il muto è rimasto spento.")
        case .mono: isMono ? String(localized: "Il mono è rimasto acceso.") : String(localized: "Il mono è rimasto spento.")
        case .mixer: isMixerOn ? String(localized: "Il mixer è rimasto acceso.") : String(localized: "Il mixer è rimasto spento.")
        case .volume: String(localized: "Il fader non è arrivato dove volevi.")
        }
    }

    var mixerText: String {
        if !isConnected { return String(localized: "Stato sconosciuto") }
        if !isMixerOn { return String(localized: "Spento: il Mac va dritto alle casse") }
        return switch openInputs {
        case 0: String(localized: "Acceso. Ingressi chiusi")
        case 1: String(localized: "Acceso. 1 ingresso aperto: si sente nelle casse")
        default: String(localized: "Acceso. \(openInputs) ingressi aperti: si sentono nelle casse")
        }
    }
}

extension OutputModel.Question {
    var turnsOn: Bool { if case .turnOnWithOpenInputs = self { true } else { false } }

    var message: String {
        switch self {
        case .turnOnWithOpenInputs(1):
            String(localized: "1 ingresso è aperto: il microfono o lo strumento collegato si sentirà subito nelle casse.")
        case .turnOnWithOpenInputs(let count):
            String(localized: "\(count) ingressi sono aperti: microfoni e strumenti collegati si sentiranno subito nelle casse.")
        case .turnOffWhileMuted:
            String(localized: "Il muto smette di agire: l'audio del Mac torna subito a volume pieno nelle casse.")
        case .turnOffWithFaderDown:
            String(localized: "Il fader smette di agire: l'audio del Mac torna subito a volume pieno nelle casse.")
        }
    }
}

enum Format {
    /// "−3,5" or "+2,0", with a real minus sign; "0,0" has no sign.
    static func decibels(_ value: Double) -> String {
        let rounded = (value * 10).rounded() / 10
        let sign = rounded < 0 ? "\u{2212}" : rounded > 0 ? "+" : ""
        return sign + abs(rounded).formatted(.number.precision(.fractionLength(1)))
    }
}

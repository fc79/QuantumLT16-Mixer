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
                String(localized: "Uscita: attiva, mixer spento")
            } else if isMuted {
                String(localized: "Uscita: in muto")
            } else {
                isMono ? String(localized: "Uscita: attiva in mono") : String(localized: "Uscita: attiva")
            }
        }
    }

    var canReconnect: Bool { status == .serviceNotResponding || status == .unsupported }

    /// What to do about it; nil when there is nothing to do.
    var statusHelp: String? {
        switch status {
        case .searching, .connected: nil
        case .cardNotConnected:
            String(localized: "Controlla il cavo USB e che la scheda sia accesa. L'app si ricollega da sola.")
        case .serviceMissing:
            String(localized: "Installalo dal sito PreSonus: l'app usa il suo servizio per parlare con la scheda.")
        case .serviceNotResponding:
            String(localized: "Senza il servizio l'app non può parlare con la scheda. Riprova; se non basta, riavvia il Mac.")
        case .unsupported:
            String(localized: "Il servizio PreSonus risponde in un modo che l'app non conosce, forse dopo un aggiornamento. Per sicurezza l'app non invia comandi.")
        }
    }

    var failureText: String? {
        guard let failure else { return nil }
        return switch failure {
        case .mute: isMuted ? String(localized: "Il muto è rimasto acceso.") : String(localized: "Il muto è rimasto spento.")
        case .mono: isMono ? String(localized: "Il mono è rimasto acceso.") : String(localized: "Il mono è rimasto spento.")
        case .mixer: isMixerOn ? String(localized: "Il mixer è rimasto acceso.") : String(localized: "Il mixer è rimasto spento.")
        default: String(localized: "Il fader non è arrivato dove volevi.")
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
    var message: String {
        switch self {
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

    /// A position, 0...1, as it is read on a strip.
    static func value(_ position: Float, _ field: Field, unit: Bool = true) -> String {
        if field.isLevel { return position <= 0 ? String(localized: "spento") : decibels(FaderScale.decibels(at: position)) }
        if field == .pan {
            let amount = Int(((position - 0.5) * 200).rounded())
            if amount == 0 { return "C" }
            return amount < 0 ? String(localized: "S \(-amount)") : String(localized: "D \(amount)")
        }
        return "\(Int((position * 100).rounded()))" + (unit ? "%" : "")
    }

    static func title(_ field: Field) -> String {
        switch field {
        case .volume: String(localized: "Fader")
        case .mute: String(localized: "Muto")
        case .solo: String(localized: "Solo")
        case .mono: String(localized: "Mono")
        case .link: String(localized: "Stereo")
        case .pan: String(localized: "Pan")
        case .width: String(localized: "Ampiezza")
        case .send1: String(localized: "Mandata a Out 3/4")
        case .send2: String(localized: "Mandata a Out 5/6")
        case .send3: String(localized: "Mandata a Out 7/8")
        case .send4: String(localized: "Mandata al Loopback")
        case .name: String(localized: "Nome")
        case .icon: String(localized: "Icona")
        case .color: String(localized: "Colore")
        }
    }

    /// The standard value, as an instruction.
    static func standard(_ field: Field) -> String {
        switch field {
        case .volume: String(localized: "Torna a 0 dB")
        case .pan: String(localized: "Torna al centro")
        case .width: String(localized: "Torna al 100%")
        default: String(localized: "Spegni la mandata")
        }
    }
}

extension MixerChannel {
    /// The name given to it, and the one printed on the card if different.
    var spokenName: String { name == label ? label : "\(name) (\(label))" }

    var disabledHelp: String {
        isDisabled ? String(localized: "Questo canale non è attivo alla frequenza di campionamento attuale") : ""
    }
}

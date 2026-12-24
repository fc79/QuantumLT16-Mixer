// The channel icons of Universal Control, by the id it stores in the card.
// Its drawings belong to PreSonus: here each one is an emoji and a name.
//
// The ids seen on real cards ("guitars/electric", and "drums/drumset" on a
// StudioLive) are the names of its picture files, lowercase and without spaces.
// Six pictures are left out, as their id cannot be told from the file name:
// Acoustic 2, Electric 2 and the four Amp (...).

import Foundation

struct ChannelIcon: Identifiable {
    let id: String
    let emoji: String
    let name: String

    struct Category: Identifiable {
        let id: String
        let name: String
        let icons: [ChannelIcon]
    }

    /// Nil when there is none; a picture we do not know has a generic one.
    static func emoji(for id: String) -> String? {
        id.isEmpty ? nil : byID[id]?.emoji ?? "🎵"
    }

    static func name(for id: String) -> String {
        if id.isEmpty { return String(localized: "Nessuna") }
        return byID[id]?.name ?? id
    }

    private static let byID = Dictionary(uniqueKeysWithValues: categories.flatMap(\.icons).map { ($0.id, $0) })

    static let categories: [Category] = [
        Category(id: "drums", name: String(localized: "Batteria"), icons: [
            ChannelIcon(id: "drums/drumset", emoji: "🥁", name: String(localized: "Batteria completa")),
            ChannelIcon(id: "drums/drumpad", emoji: "🎛️", name: String(localized: "Pad")),
            ChannelIcon(id: "drums/kick", emoji: "🥁", name: String(localized: "Cassa")),
            ChannelIcon(id: "drums/kickin", emoji: "🥁", name: String(localized: "Cassa, dentro")),
            ChannelIcon(id: "drums/kickout", emoji: "🥁", name: String(localized: "Cassa, fuori")),
            ChannelIcon(id: "drums/snare", emoji: "🥁", name: String(localized: "Rullante")),
            ChannelIcon(id: "drums/snaretop", emoji: "🥁", name: String(localized: "Rullante, sopra")),
            ChannelIcon(id: "drums/snarebottom", emoji: "🥁", name: String(localized: "Rullante, sotto")),
            ChannelIcon(id: "drums/hihat", emoji: "🥁", name: String(localized: "Charleston")),
            ChannelIcon(id: "drums/hightom", emoji: "🥁", name: String(localized: "Tom alto")),
            ChannelIcon(id: "drums/midtom", emoji: "🥁", name: String(localized: "Tom medio")),
            ChannelIcon(id: "drums/racktom", emoji: "🥁", name: String(localized: "Tom sospeso")),
            ChannelIcon(id: "drums/floortom", emoji: "🥁", name: String(localized: "Timpano a terra")),
            ChannelIcon(id: "drums/oh", emoji: "🎙️", name: String(localized: "Panoramici")),
            ChannelIcon(id: "drums/ohleft", emoji: "🎙️", name: String(localized: "Panoramico sinistro")),
            ChannelIcon(id: "drums/ohright", emoji: "🎙️", name: String(localized: "Panoramico destro")),
            ChannelIcon(id: "drums/roommic", emoji: "🎙️", name: String(localized: "Microfono d'ambiente")),
        ]),
        Category(id: "percussion", name: String(localized: "Percussioni"), icons: [
            ChannelIcon(id: "percussion/miscperc", emoji: "🪇", name: String(localized: "Percussioni varie")),
            ChannelIcon(id: "percussion/bell", emoji: "🔔", name: String(localized: "Campana")),
            ChannelIcon(id: "percussion/bongos", emoji: "🪘", name: String(localized: "Bonghi")),
            ChannelIcon(id: "percussion/chimes", emoji: "🎐", name: String(localized: "Chimes")),
            ChannelIcon(id: "percussion/congas", emoji: "🪘", name: String(localized: "Congas")),
            ChannelIcon(id: "percussion/cowbell", emoji: "🔔", name: String(localized: "Campanaccio")),
            ChannelIcon(id: "percussion/cymbal", emoji: "🥁", name: String(localized: "Piatto")),
            ChannelIcon(id: "percussion/cymbals", emoji: "🥁", name: String(localized: "Piatti")),
            ChannelIcon(id: "percussion/handpan", emoji: "🪘", name: String(localized: "Handpan")),
            ChannelIcon(id: "percussion/kalimba", emoji: "🎶", name: String(localized: "Kalimba")),
            ChannelIcon(id: "percussion/orchestralbassdrum", emoji: "🥁", name: String(localized: "Grancassa")),
            ChannelIcon(id: "percussion/shakers", emoji: "🪇", name: String(localized: "Shaker")),
            ChannelIcon(id: "percussion/steeldrum", emoji: "🪘", name: String(localized: "Steel drum")),
            ChannelIcon(id: "percussion/tambourine", emoji: "🪘", name: String(localized: "Tamburello")),
            ChannelIcon(id: "percussion/timbales", emoji: "🪘", name: String(localized: "Timbales")),
            ChannelIcon(id: "percussion/timpani", emoji: "🥁", name: String(localized: "Timpani")),
            ChannelIcon(id: "percussion/triangle", emoji: "🔺", name: String(localized: "Triangolo")),
            ChannelIcon(id: "percussion/washboard", emoji: "🎶", name: String(localized: "Washboard")),
            ChannelIcon(id: "percussion/woodblock", emoji: "🎶", name: String(localized: "Woodblock")),
            ChannelIcon(id: "percussion/xylophone", emoji: "🎶", name: String(localized: "Xilofono")),
        ]),
        Category(id: "guitars", name: String(localized: "Chitarre"), icons: [
            ChannelIcon(id: "guitars/guitars", emoji: "🎸", name: String(localized: "Chitarre")),
            ChannelIcon(id: "guitars/acoustic", emoji: "🎸", name: String(localized: "Chitarra acustica")),
            ChannelIcon(id: "guitars/electric", emoji: "🎸", name: String(localized: "Chitarra elettrica")),
            ChannelIcon(id: "guitars/bass", emoji: "🎸", name: String(localized: "Basso")),
            ChannelIcon(id: "guitars/banjo", emoji: "🪕", name: String(localized: "Banjo")),
            ChannelIcon(id: "guitars/dobro", emoji: "🪕", name: String(localized: "Dobro")),
            ChannelIcon(id: "guitars/mandolin", emoji: "🪕", name: String(localized: "Mandolino")),
            ChannelIcon(id: "guitars/pedalsteel", emoji: "🎸", name: String(localized: "Pedal steel")),
            ChannelIcon(id: "guitars/shamisen", emoji: "🪕", name: String(localized: "Shamisen")),
            ChannelIcon(id: "guitars/sitar", emoji: "🪕", name: String(localized: "Sitar")),
            ChannelIcon(id: "guitars/ukulele", emoji: "🎸", name: String(localized: "Ukulele")),
        ]),
        Category(id: "keyboards", name: String(localized: "Tastiere"), icons: [
            ChannelIcon(id: "keyboards/keyboards", emoji: "🎹", name: String(localized: "Tastiere")),
            ChannelIcon(id: "keyboards/keys", emoji: "🎹", name: String(localized: "Tasti")),
            ChannelIcon(id: "keyboards/piano", emoji: "🎹", name: String(localized: "Pianoforte")),
            ChannelIcon(id: "keyboards/synth", emoji: "🎹", name: String(localized: "Sintetizzatore")),
            ChannelIcon(id: "keyboards/organ", emoji: "🎹", name: String(localized: "Organo")),
            ChannelIcon(id: "keyboards/pipeorgan", emoji: "🎹", name: String(localized: "Organo a canne")),
            ChannelIcon(id: "keyboards/accordion", emoji: "🪗", name: String(localized: "Fisarmonica")),
            ChannelIcon(id: "keyboards/clavinet", emoji: "🎹", name: String(localized: "Clavinet")),
            ChannelIcon(id: "keyboards/harpsichord", emoji: "🎹", name: String(localized: "Clavicembalo")),
            ChannelIcon(id: "keyboards/keyboardstoptier", emoji: "🎹", name: String(localized: "Tastiera sopra")),
            ChannelIcon(id: "keyboards/keyboardsbottomtier", emoji: "🎹", name: String(localized: "Tastiera sotto")),
            ChannelIcon(id: "keyboards/vibraphone", emoji: "🎶", name: String(localized: "Vibrafono")),
        ]),
        Category(id: "vocals", name: String(localized: "Voci"), icons: [
            ChannelIcon(id: "vocals/vocals", emoji: "🎤", name: String(localized: "Voce")),
            ChannelIcon(id: "vocals/leadvocals", emoji: "🎤", name: String(localized: "Voce principale")),
            ChannelIcon(id: "vocals/backupvocals", emoji: "🎤", name: String(localized: "Cori")),
            ChannelIcon(id: "vocals/vocalmic", emoji: "🎤", name: String(localized: "Microfono da voce")),
            ChannelIcon(id: "vocals/microphone", emoji: "🎤", name: String(localized: "Microfono")),
            ChannelIcon(id: "vocals/wirelessmic", emoji: "🎤", name: String(localized: "Radiomicrofono")),
            ChannelIcon(id: "vocals/speech", emoji: "💬", name: String(localized: "Parlato")),
            ChannelIcon(id: "vocals/choir", emoji: "👥", name: String(localized: "Coro")),
            ChannelIcon(id: "vocals/choirsingle", emoji: "👤", name: String(localized: "Corista")),
            ChannelIcon(id: "vocals/crowdambient", emoji: "👏", name: String(localized: "Pubblico")),
            ChannelIcon(id: "vocals/vocalque", emoji: "🎤", name: String(localized: "Voce in cuffia")),
        ]),
        Category(id: "strings", name: String(localized: "Archi"), icons: [
            ChannelIcon(id: "strings/stringsection", emoji: "🎻", name: String(localized: "Sezione d'archi")),
            ChannelIcon(id: "strings/violin", emoji: "🎻", name: String(localized: "Violino")),
            ChannelIcon(id: "strings/fiddle", emoji: "🎻", name: String(localized: "Fiddle")),
            ChannelIcon(id: "strings/viola", emoji: "🎻", name: String(localized: "Viola")),
            ChannelIcon(id: "strings/cello", emoji: "🎻", name: String(localized: "Violoncello")),
            ChannelIcon(id: "strings/uprightbass", emoji: "🎻", name: String(localized: "Contrabbasso")),
            ChannelIcon(id: "strings/harp", emoji: "🎶", name: String(localized: "Arpa")),
        ]),
        Category(id: "brass", name: String(localized: "Ottoni"), icons: [
            ChannelIcon(id: "brass/brasssection", emoji: "🎺", name: String(localized: "Sezione di ottoni")),
            ChannelIcon(id: "brass/trumpet", emoji: "🎺", name: String(localized: "Tromba")),
            ChannelIcon(id: "brass/cornet", emoji: "🎺", name: String(localized: "Cornetta")),
            ChannelIcon(id: "brass/flugelhorn", emoji: "🎺", name: String(localized: "Flicorno")),
            ChannelIcon(id: "brass/frenchhorn", emoji: "🎺", name: String(localized: "Corno francese")),
            ChannelIcon(id: "brass/trombone", emoji: "🎺", name: String(localized: "Trombone")),
            ChannelIcon(id: "brass/tuba", emoji: "🎺", name: String(localized: "Tuba")),
        ]),
        Category(id: "woodwinds", name: String(localized: "Legni"), icons: [
            ChannelIcon(id: "woodwinds/woodwinds", emoji: "🎷", name: String(localized: "Legni")),
            ChannelIcon(id: "woodwinds/sax", emoji: "🎷", name: String(localized: "Sax")),
            ChannelIcon(id: "woodwinds/saxophone", emoji: "🎷", name: String(localized: "Sassofono")),
            ChannelIcon(id: "woodwinds/sopranosaxophone", emoji: "🎷", name: String(localized: "Sax soprano")),
            ChannelIcon(id: "woodwinds/altosaxophone", emoji: "🎷", name: String(localized: "Sax contralto")),
            ChannelIcon(id: "woodwinds/tenorsaxophone", emoji: "🎷", name: String(localized: "Sax tenore")),
            ChannelIcon(id: "woodwinds/baritonesaxophone", emoji: "🎷", name: String(localized: "Sax baritono")),
            ChannelIcon(id: "woodwinds/flute", emoji: "🪈", name: String(localized: "Flauto")),
            ChannelIcon(id: "woodwinds/clarinet", emoji: "🪈", name: String(localized: "Clarinetto")),
            ChannelIcon(id: "woodwinds/bassclarinet", emoji: "🪈", name: String(localized: "Clarinetto basso")),
            ChannelIcon(id: "woodwinds/oboe", emoji: "🪈", name: String(localized: "Oboe")),
            ChannelIcon(id: "woodwinds/bassoon", emoji: "🪈", name: String(localized: "Fagotto")),
        ]),
        Category(id: "other", name: String(localized: "Altro"), icons: [
            ChannelIcon(id: "other/band", emoji: "👥", name: String(localized: "Gruppo")),
            ChannelIcon(id: "other/beard", emoji: "🧔", name: String(localized: "Barba")),
            ChannelIcon(id: "other/broadcast", emoji: "📡", name: String(localized: "Trasmissione")),
            ChannelIcon(id: "other/computer", emoji: "💻", name: String(localized: "Computer")),
            ChannelIcon(id: "other/cryroom", emoji: "🚼", name: String(localized: "Sala bimbi")),
            ChannelIcon(id: "other/delayfill", emoji: "🔊", name: String(localized: "Casse di ritardo")),
            ChannelIcon(id: "other/dibox", emoji: "🔌", name: String(localized: "DI box")),
            ChannelIcon(id: "other/externalfx", emoji: "🎛️", name: String(localized: "Effetto esterno")),
            ChannelIcon(id: "other/firewire", emoji: "🔌", name: String(localized: "FireWire")),
            ChannelIcon(id: "other/fohmain", emoji: "🔊", name: String(localized: "Casse principali")),
            ChannelIcon(id: "other/fx", emoji: "✨", name: String(localized: "Effetti")),
            ChannelIcon(id: "other/handclap", emoji: "👏", name: String(localized: "Battito di mani")),
            ChannelIcon(id: "other/headphones", emoji: "🎧", name: String(localized: "Cuffie")),
            ChannelIcon(id: "other/iem", emoji: "🎧", name: String(localized: "Auricolari")),
            ChannelIcon(id: "other/ipad", emoji: "📱", name: String(localized: "iPad")),
            ChannelIcon(id: "other/ipod", emoji: "🎵", name: String(localized: "iPod")),
            ChannelIcon(id: "other/metronome", emoji: "⏱️", name: String(localized: "Metronomo")),
            ChannelIcon(id: "other/microphone", emoji: "🎤", name: String(localized: "Microfono")),
            ChannelIcon(id: "other/mix", emoji: "🎚️", name: String(localized: "Mix")),
            ChannelIcon(id: "other/phone", emoji: "📱", name: String(localized: "Cellulare")),
            ChannelIcon(id: "other/rock", emoji: "🤘", name: String(localized: "Rock")),
            ChannelIcon(id: "other/sidefillmonitor", emoji: "🔊", name: String(localized: "Monitor laterale")),
            ChannelIcon(id: "other/smiley", emoji: "🙂", name: String(localized: "Faccina")),
            ChannelIcon(id: "other/sub", emoji: "🔊", name: String(localized: "Subwoofer")),
            ChannelIcon(id: "other/tablet", emoji: "📱", name: String(localized: "Tablet")),
            ChannelIcon(id: "other/talkback", emoji: "💬", name: String(localized: "Talkback")),
            ChannelIcon(id: "other/telephone", emoji: "☎️", name: String(localized: "Telefono")),
            ChannelIcon(id: "other/thumbup", emoji: "👍", name: String(localized: "Pollice in su")),
            ChannelIcon(id: "other/turntable", emoji: "💿", name: String(localized: "Giradischi")),
            ChannelIcon(id: "other/video", emoji: "🎬", name: String(localized: "Video")),
            ChannelIcon(id: "other/wedgemonitor", emoji: "🔊", name: String(localized: "Monitor da palco")),
            ChannelIcon(id: "other/wirelessmic", emoji: "🎤", name: String(localized: "Radiomicrofono")),
        ]),
    ]
}

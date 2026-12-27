import Foundation

extension AutoWire {
    /// What makes a design about music (ADR-049). The catalog's own media keywords include everyday words
    /// ("title", "next", "back", "source", "length"), and a play icon also starts a timer, so none of
    /// those may turn a widget into a player on their own.
    enum MediaEvidence {
        static let words = ["song", "songs", "music", "now playing", "spotify", "soundcloud", "anghami", "artist", "singer", "album",
                            "playlist", "podcast", "lyrics", "media player", "music player", "أغنية", "اغنية", "أغاني", "اغاني", "موسيقى", "الفنان",
                            "المطرب", "ألبوم", "الألبوم", "بودكاست"]
        /// Enough together with a play or pause icon.
        static let playerWords = ["player", "track", "مشغل", "مشغّل"]
        static let icons: Set<String> = ["music.note", "music.note.list", "music.mic", "forward.end.fill", "forward.fill", "backward.end.fill", "backward.fill"]
        static let playIcons: Set<String> = ["play.fill", "pause.fill"]
        static let glyphs = ["⏮", "⏭", "⏪", "⏩"]
        static let bindings: Set<String> = ["media.title", "media.artist", "media.album", "media.artwork", "media.progress", "media.elapsed",
                                            "media.duration", "media.remaining"]

        static func isPresent(corpus: String, icons shown: Set<String>, bindings bound: [String]) -> Bool {
            func says(_ list: [String]) -> Bool { list.contains { Keyword.occurs($0, in: corpus) } }
            return says(words) || !icons.isDisjoint(with: shown) || glyphs.contains { corpus.contains($0) }
                || !bindings.isDisjoint(with: bound) || (!playIcons.isDisjoint(with: shown) && says(playerWords))
        }
    }
}

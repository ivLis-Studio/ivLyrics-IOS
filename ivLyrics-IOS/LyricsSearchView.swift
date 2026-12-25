import SwiftUI
import UIKit

/// Lyrics search: ivLyrics without Spotify. A song found by title and artist plays its lyrics
/// on the app's own timer, so the lyrics page, translation and pronunciation work at once.
struct LyricsSearchSheet: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var model: AppViewModel
    @State private var title = ""
    @State private var artist = ""
    /// The fields are not focused on appear: on iPad the page stays visible beside the sheet,
    /// and a keyboard raised by the sheet itself kept the two laying each other out.
    @State private var titleFocused = false
    @State private var artistFocused = false

    private var canSearch: Bool { !title.trimmed.isEmpty && !artist.trimmed.isEmpty }

    var body: some View {
        SettingsSheet(title: settings.t("lyrics_search.title"), detail: settings.t("lyrics_search.desc"),
                      detailIdentifier: "lyrics-search.description", closeIdentifier: "lyrics-search.close",
                      close: .with { model.lyricsSearchPresented = false }) {
            VStack(alignment: .leading, spacing: 16) {
                field("field.title", $title, identifier: "lyrics-search.title", submit: .next, focus: $titleFocused) { artistFocused = true }
                field("field.artist", $artist, identifier: "lyrics-search.artist", submit: .search, focus: $artistFocused, onSubmit: search)
                Text(settings.t("lyrics_search.timer_note"))
                    .settingsText(.detail)
                    .foregroundStyle(SettingsTheme.palette(settings.settingsTheme).text3)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, SettingsMetrics.sheetInset)
            .padding(.top, 4)
        } buttons: {
            VStack(spacing: 6) {
                SettingsSheetButtons(primary: .init(title: settings.t("lyrics_search.submit"), kind: .primary,
                                                    identifier: "lyrics-search.submit", action: search))
                    .disabled(!canSearch)
                if model.offersLyricsSearch {
                    Button { model.connectSpotifyFromLyricsSearch() } label: {
                        SettingsButtonLabel(title: settings.t("lyrics_search.connect_spotify"))
                    }
                    .buttonStyle(SettingsButtonStyle(kind: .text, fullWidth: true))
                    .accessibilityIdentifier("lyrics-search.connect")
                }
            }
        }
        .onAppear {
            // Searching again starts from the searched song on screen.
            if let track = model.currentTrack, track.isLocalTimeline {
                title = track.title
                artist = track.artist
            }
        }
    }

    private func field(_ key: String, _ text: Binding<String>, identifier: String, submit: UIReturnKeyType, focus: Binding<Bool>,
                       onSubmit: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(settings.t(key))
                .settingsText(.value)
                .foregroundStyle(SettingsTheme.palette(settings.settingsTheme).text2)
                .accessibilityHidden(true)
            SettingsTextField(title: settings.t(key), text: text, kind: .words, identifier: identifier, submit: submit, focus: focus,
                              onSubmit: onSubmit)
        }
    }

    private func search() {
        // The sheet can still be tapped while it slides away.
        guard canSearch, model.lyricsSearchPresented else { return }
        titleFocused = false
        artistFocused = false
        model.searchLyricsWithoutSpotify(title: title, artist: artist)
    }
}

/// The player page while nothing from Spotify is playing: lyrics search or a Spotify connection.
struct LyricsSearchEntryCard: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var model: AppViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 5) {
                Text(settings.t("lyrics_search.empty_title"))
                    .font(.pretendard(17, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                Text(settings.t("lyrics_search.empty_desc"))
                    .font(.pretendard(13))
                    .foregroundStyle(.white.opacity(0.72))
                    .fixedSize(horizontal: false, vertical: true)
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { searchButton; connectButton }
                VStack(spacing: 8) { searchButton; connectButton }
            }
        }
        .foregroundStyle(.white)
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.black.opacity(0.26), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(.white.opacity(0.09)))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("main.lyrics-search-card")
    }

    private var searchButton: some View {
        Button { model.presentLyricsSearch() } label: {
            Label(settings.t("lyrics_search.title"), systemImage: "magnifyingglass")
                .font(.pretendard(15, weight: .semibold))
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 14)
                .frame(maxWidth: .infinity, minHeight: 44)
                .foregroundStyle(.black)
                .background(.white, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("main.lyrics-search")
    }

    private var connectButton: some View {
        Button { model.connectSpotifyOrOpenSetup() } label: {
            Label(settings.t("lyrics_search.connect_spotify"), systemImage: "link")
                .font(.pretendard(15, weight: .semibold))
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 14)
                .frame(maxWidth: .infinity, minHeight: 44)
                .foregroundStyle(.white)
                .background(.white.opacity(0.14), in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("main.connect-spotify")
    }
}

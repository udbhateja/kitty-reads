import SwiftUI

/// "Members": friends with their chapter and progress, then the AI members,
/// and a share button for the invite code at the bottom.
struct ClubMembersView: View {
    let model: ClubScreenModel

    private var room: ClubRoom { model.room }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if model.isOffline {
                    NoteStrip(icon: "wifi.slash", text: "No internet. Chapters may not be up to date.")
                        .padding(.top, 16)
                }

                ClubSectionName(text: "Friends")
                    .padding(.top, 20)
                    .padding(.horizontal, Spacing.screenEdge)

                VStack(alignment: .leading, spacing: 14) {
                    ForEach(room.sortedMembers) { member in
                        FriendRow(member: member, isMe: member.userID == room.myUserID)
                    }
                }
                .padding(.top, 10)
                .padding(.horizontal, Spacing.screenEdge)

                if model.showsInvite {
                    Text("No friends here yet. Share the code so they can join.")
                        .textStyle(.hint)
                        .foregroundStyle(Color.inkSoft)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 14)
                        .padding(.horizontal, Spacing.screenEdge)
                }

                ClubSectionName(text: "AI members")
                    .padding(.top, 28)
                    .padding(.horizontal, Spacing.screenEdge)

                VStack(alignment: .leading, spacing: 14) {
                    ForEach(AIMember.allCases) { member in
                        AIMemberRow(member: member, chapter: room.myChapter)
                    }
                }
                .padding(.top, 10)
                .padding(.horizontal, Spacing.screenEdge)
            }
            .padding(.bottom, 24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            InviteBar(club: model.club)
        }
    }
}

/// A friend: tile, name, "Chapter 9", and the reader's progress bar under them.
/// I come first, as "You". Chapter numbers only, never chapter names.
private struct FriendRow: View {
    let member: ClubMember
    let isMe: Bool

    var body: some View {
        let name = isMe ? "You" : member.name
        HStack(alignment: .top, spacing: 12) {
            LetterTile(name: member.name, userID: member.userID, isMe: isMe, size: 44)

            VStack(alignment: .leading, spacing: 6) {
                // At large text sizes the chapter goes under the name.
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        nameText(name)
                        Spacer(minLength: 0)
                        chapterText
                    }
                    VStack(alignment: .leading, spacing: 0) {
                        nameText(name)
                        chapterText
                    }
                }
                PaperProgressBar(value: member.chapterProgress)
                    .accessibilityHidden(true)
            }
        }
        .frame(minHeight: 46)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(name), Chapter \(member.currentChapter)")
    }

    private func nameText(_ name: String) -> some View {
        Text(name)
            .textStyle(.suggestion)
            .foregroundStyle(Color.ink)
            .lineLimit(1)
    }

    private var chapterText: some View {
        Text("Chapter \(member.currentChapter)")
            .textStyle(.label)
            .foregroundStyle(Color.ink)
    }
}

/// An AI member: picture, name, and "AI member. On Chapter 2, like you".
private struct AIMemberRow: View {
    let member: AIMember
    let chapter: Int

    @Environment(\.colorScheme) private var colorScheme
    @ScaledMetric(relativeTo: .body) private var pictureSize: CGFloat = 44

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            MemberPicture(member: member, size: pictureSize, edge: colorScheme == .dark ? 1 : nil)
            VStack(alignment: .leading, spacing: 0) {
                Text(member.name)
                    .textStyle(.suggestion)
                    .foregroundStyle(Color.ink)
                Text("AI member. On Chapter \(chapter), like you")
                    .textStyle(.hint)
                    .foregroundStyle(Color.inkSoft)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }
}

/// The bottom row: a full-width outlined "Share code KT7Q4M". Always there.
private struct InviteBar: View {
    let club: Club

    var body: some View {
        ShareLink(item: ClubInvite.message(for: club)) {
            Label("Share code \(club.inviteCode)", systemImage: "square.and.arrow.up")
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.paper(.outlined))
        .accessibilityLabel("Share the code \(club.inviteCode.map(String.init).joined(separator: " "))")
        .padding(.horizontal, Spacing.screenEdge)
        .padding(.vertical, 12)
        .background(Color.page.ignoresSafeArea(.container, edges: .bottom))
    }
}

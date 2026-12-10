# PRD: Mobile community moderator tools

Repo: coves-mobile. Status: approved by Bretton 2026-12-05 (recommendations accepted; follow the web build's standards).
Branch: `prd/prd_mobile_community_moderators` off `origin/main` 85ef4ae.
Backend: coves `origin/main` (community moderators landed in f56fa8ba, deployed). Behavior reference: backend `docs/PRD_COMMUNITY_MODERATORS.md`, `docs/MODERATION.md`, lexicons under `internal/atproto/lexicon/social/coves/community/` and `moderation/getCommunityState.json`.
Web counterpart: coves-frontend `docs/PRD_WEB_COMMUNITY_MODERATORS.md` (branch `prd/prd_web_community_moderators`, built, unmerged; on home-pc). Where this PRD is silent, the web build's behavior and copy are the standard. Mobile follows its product decisions and contracts; it does not depend on its code.

## 1. What mobile has today

Admin moderation is already at parity with the web admin tools (built in `docs/PRD_MOBILE_MODERATION_ADMIN.md`, Phase B):

| Web admin feature | Mobile |
|---|---|
| Remove post / comment (reason + private note) | Yes: post card menu, comment menu (`post_admin_tools.dart`, `comment_card.dart`, `moderation_action_sheet.dart`) |
| Restore post (tombstone) / comment (placeholder) | Yes (`post_detail_loader.dart`, `comment_card.dart`) |
| Mark NSFW / retract NSFW label | Yes, posts |
| Public modlog with filters, pagination | Yes, `/modlog` from Explore (`modlog_screen.dart`) |
| Admin modlog with private notes, restore from row | Yes, switched on by `getViewerAuthority.instanceAdmin` |
| Report submission | Yes (`report_dialog.dart`, `admin.submitReport`) |
| Read-side tombstone copy for community removals | Yes, `[Removed by community moderator]` (`removal_copy.dart`) |

Community moderation on mobile: nothing. No client reads `viewer.communityModeration`, `viewer.role`, `viewer.invitation` or `viewer.banned`, and none of the `social.coves.community.*` moderator procedures are in `coves_api_service.dart`. Notifications know only `postReply`, `commentReply`, `mention`, `upvote`.

The separate admin panel (`communities_admin_panel.dart`: create community, change community avatar, gated by the hardcoded `kAdminHandles`) is being reworked in another thread (branch `claude/project-thread-4k1qd1`). This PRD does not touch it.

## 2. Product decisions

Carried from the backend and web PRDs, not reopened: owner and moderator roles; invite then accept; moderators are public; roles only in communities this instance hosts; instance admins can take any community action; no moderator NSFW marking; banning does not remove content.

Decided (Bretton 2026-12-05, see § 7):

1. Capabilities come only from the server: per item `viewer.communityModeration`, per community `viewer.role` and `viewer.communityModeration`. Show only listed actions. Same session-stamp rule as the admin tools (`admin_tools_gate.dart`).
2. Community actions sit in the same post and comment menus as the admin actions.
3. When an action is in both `viewer.moderation` and `viewer.communityModeration`, the menu shows one item and the sheet asks "Act as: Community / Coves admin". Default Community when the viewer holds a role there, else Coves admin. Post and comment views carry no role, so when both authorities apply the sheet reads the viewer's role with `community.getActorRoles(actor = viewer DID)` (web Q6).
4. A "Mod tools" entry on the community screen opens one screen with sections Banned accounts, Team, Reports (web tab order), and a Modlog link. A section shows only when the viewer may use it.
5. Ban durations match web as built: 3, 7, 30, 90, 365 days, permanent; 7 days preselected.
6. Menus and pickers close on scroll (CLAUDE.md); bottom sheets are exempt.

## 3. Requirements

- **M1 Remove and restore with community authority.** Post card menu, comment menu, post tombstone and comment placeholder offer Remove / Restore when `communityModeration` lists them. Remove: removal code picker (`rule-violation`, `spam`, `off-topic`, `illegal-content`, `harassment`, `doxing`, `moderator-discretion`) and an optional "Message to the author" (1000 graphemes), labelled as shown to the author. Restore: no reason. Act-as choice per decision 3. In-place updates use the existing `PostChangeBroadcast` / comment change paths. A comment removed by both authorities offers a restore per decision in force.
- **M2 Author's notice.** When `postView.communityRemoval` is present, the author sees "Removed by the community's moderators", the code as text, and the message if any.
- **M3 Ban author.** Post and comment menus offer "Ban from community" when `ban-author` is listed: optional reason (shown to the banned account) and duration. `SubjectHoldsRole` has its own message.
- **M4 Community screen.** Moderators list (owner first, linked to profiles); role badge; Mod tools entry; banned-viewer notice with reason and expiry (or permanent); "Moderated on <instance>" for bridged communities.
- **M5 Invitations.** Banner on the community screen when `viewer.invitation` is set, Accept / Decline; an ownership offer says the current owner becomes a moderator. New `communityInvitation` notification row opens the community with an invitation marker; if the invitation is gone, the screen says "This invitation is no longer open". `InvitationLapsed`, `InvitationNotOpen`, `InvitationNotFound`, `InvitationStale` each replace the banner with their message.
- **M6 Banned accounts.** `listBans` with pagination: account, reason, expiry, in force. Unban on in-force rows. "Ban an account" by handle or DID.
- **M7 Team.** Owner or admin: invite by handle or DID, pending invitations with expiry, remove a moderator, offer ownership to a moderator (instance admin also gets a handle/DID input for ownerless recovery). Moderator: Resign (`OwnerMustTransfer` for the owner). Ownerless community says an instance admin must assign an owner. Every team error in the web PRD § 3 gets its own message.
- **M8 Reports.** `listReports` with pagination: the reported post or comment (or why it can't be shown), reasons, count, last reported. Remove (always community authority, offered on every queued item whatever its viewer state, since `listReports` serves views with no `viewer`; the server authorizes, web Q13) and Dismiss. New `communityReport` notification row opens the queue.
- **M9 Modlog.** Rows for bans, unbans, role granted, role removed, ownership transferred, with the role named; `adminActing` rows say a Coves admin acted for the community. Mod tools links to the modlog filtered to the community.

Every action: `moderation.getCommunityState` → one procedure with `expectedVersion` and an idempotency key, reused only on retry. Error handling follows the admin flow where names match (`StateConflict`, `IdempotencyConflict`, `ModerationUnavailable`, `RateLimitExceeded`, `Forbidden` drops the action and reloads the item).

## 4. Chunks

Each chunk is one `/tdd` unit with its own tests; screens get emulator screenshots.

1. **Contract models and API.** Parse the new viewer fields on posts, comments, `removedPost`, community; `communityRemoval`; all community moderator procedures and reads in `CovesApiService`; error names in `moderation_errors.dart`.
2. **Community action core.** Generalize `admin_moderation_flow.dart` to take an authority (instance or community): state read, version, idempotency, retry, error mapping.
3. **Post remove / restore** from the card menu and tombstone, with the Act-as choice in `moderation_action_sheet.dart`.
4. **Comment remove / restore**, including the dual-decision case.
5. **Author's community removal notice** (M2).
6. **Ban author** from post and comment menus (M3).
7. **Community screen**: moderators list, role badge, Mod tools entry, banned notice, bridged note (M4).
8. **Invitations**: banner, accept / decline, notification row (M5).
9. **Mod tools screen and Banned accounts** (M6).
10. **Team** (M7).
11. **Reports queue and its notification row** (M8).
12. **Modlog community entries and the community-filtered link** (M9).

Chunks 3 to 6 depend on 1 and 2. 9 to 11 depend on 7. 12 depends only on 1.

## 5. Out of scope

Community settings editing (web W7; see Q1). Moderator NSFW. Removing content on ban. Rules, locks, pins. Bridged-community moderation. A "communities I moderate" list. The admin panel and its gating (other thread). Backend changes.

## 6. Testing and release

- Host tests per chunk; widget tests for each sheet, menu and section.
- Emulator checks on the local stack with real accounts: an owner, a moderator, a member and an instance admin in a locally hosted community. Remove and restore a post and comment, ban and unban, invite and accept, transfer ownership, dismiss a report.
- Ops prerequisite before release: production Caddy must route the new `social.coves.community.*` procedures and queries and `social.coves.moderation.getCommunityState` to the AppView (same as web).
- `/second-opinion` before merge; push to Tangled and GitHub.

## 7. Decisions

Resolved (Bretton, 2026-12-05):

- Q1. Community settings editing is deferred on mobile (web has it as W7).
- Q2. The report queue (M8) is in this round.
- Q3. Act-as default: Community when the viewer holds a role in the item's community, else Coves admin, with the role read per decision 3.
- Q4. Ban durations: 3, 7, 30, 90 and 365 days, plus permanent; 7 days preselected, permanent never preselected.
- Q5. Mod tools is one screen reached from the community screen.

Known backend issue (web Q12, open, does not block): after a Coves admin removal in a hosted community, Restore offers Act-as and defaults to Community because the mirror record is served as a community removal. Mobile behaves as web does until the backend changes.

## Implementation notes

Built by `/prd-loop` on `prd/prd_mobile_community_moderators` (base c06ee3a), 2026-12-05 to 2026-12-06. Not merged to main.

### Chunks

- 01 Community removal of a post (core, contract pieces, menu and sheet) — ce2f7c4
- 02 Post restore with community authority, Act-as, restore catch-up re-reads — 24b5eb0
- 03 Removed posts stay in place as tombstones across feeds — 2064ab5
- 04 Comment remove / restore with community authority — 93ddd28
- 05 Author's community removal notice — 7052ff8
- 05b Restore from the menu of a live community-removed post — ef2b46c
- 06 Ban author from post and comment menus — dfdbee9
- 07 Community screen: moderators, role badge, banned notice, bridged note — ab1e56b
- 08 Invitations: banner, accept / decline, notification row — a124098
- 09 Mod tools entry and screen, Banned accounts — 869770e
- 10 Team section — 09f8fff
- 11 Reports queue and its notification row — 2b4b530
- 12 Modlog community entries and the community-filtered link — 8c409aa

PRD § 4 chunk 1 (contract models and API) was dissolved: each parser and endpoint landed with the chunk that first uses it. Chunk 03 and 05b were added; PRD chunk N = loop chunk N for N ≥ 4.

### Notes for later work

Contract and services
- `getViewerAuthority.hasCommunityRole` is not parsed (no consumer on mobile or web).
- Message limits are checked on the trimmed text before sending: removal message 1000 graphemes / 10000 UTF-8 bytes, ban reason 2000 graphemes / 20000 bytes.
- `lib/services/log_redaction.dart` lists private community procedures by exact path in `_privateCommunityModerationPaths`. A `social.coves.community.` prefix would break the public `community.list`/`get` logs and tests, so each new moderation endpoint must be added there.
- `ModerationError.fromException`: `RateLimitExceeded`/429, `PostNotFound`, `CommentNotFound`, invitation and invitee codes map to their own codes only under community authority; instance authority falls through to `unknown`.
- Community `Forbidden` maps to `reloadSubject` (re-read, never revoke). If the post re-read fails, the shown post is re-broadcast with `communityModeration` emptied.
- `newModerationIdempotencyKey()` (admin_moderation_flow.dart) is shared by admin and community flows. `CommunityModerationFlow` takes an injectable clock; `submitBan` fixes `expiresAt` once per submission so retry resends it.
- Submission types: `CommunitySubmission` (idempotency key, abstract `int? expectedVersion`); sealed `CommunityVersionedSubmission` parents the 8 versioned submissions (`CommunityContentSubmission` → Removal/Restore with `CommunityContentKind { post, comment }`, ban, unban, invitation answer, team); `CommunityReportDismissalSubmission` is versionless. `retainedSubmission` + `retry()` reuse the same body and key.
- `getActorRoles` throws `ApiException` on malformed roles; `defaultActingAuthority` turns any lookup failure into Coves admin.
- Instance restores run catch-up re-reads at 300/700/1500 ms (`rereadWhileCommunityRecordLags`, lib/services/community_record_catch_up.dart) for posts and comments.
- Handles resolve through `CovesApiService.resolveHandle` (the AppView, so local PLC in dev), never a public Bluesky endpoint. `inviteModerator` / `offerOwnership` take a handle directly.
- Copy where the PRD is silent comes from coves-frontend `en.json` (`moderation.communityAction`, `moderation.authorityChoice`, `post.communityRemoval`, notifications).

Posts and feeds
- Post menu: separate community "Remove" row only when admin remove is unavailable; with both, one "Remove post" row with Act-as. Live community-removed posts offer "Restore post" on `CommunityModerationCapability.restore`; admin-only restore on a live post is not offered (web parity). One `_communityToolAllowed(capability)` helper gates community rows. Ban row hidden on the viewer's own post or comment.
- Sealed `PostTombstone` (`PostGetModerated`, `PostGetCommunityRemoved`) in post_get_result.dart; `PostChangeBroadcast.withholdPost(PostTombstone)`; `FeedViewPost.tombstone` / `withTombstone(null)` clears. Any `PostReplaced` means "the post is live" and clears a tombstone.
- Removal tools do one `getPost` re-read after success: tombstone → withhold; `ApiException` → drop row with "Post removed, but the view could not refresh." Restore publishes its re-read on every path.
- `PostDetailScreen.onPostRemoved` is a `VoidCallback` (author deletions only). The detail loader subscribes to the broadcast (nullable in tests).
- `MultiFeedProvider._replacementsDuringLoad` is an ordered list of per-URI changes (replace and withhold) applied when an in-flight page lands.
- `PostView.copyWith(communityRemoval: null)` keeps the old removal; build a fresh `PostView` to clear it.
- `CommunityRemoval {code, reason?}` (lib/models/post.dart); labels in lib/utils/removal_copy.dart (unknown code → "Other reason").

Comments
- Community comment tools need `parentPost` for the community DID; without it no community items show. Labels: community-only "Remove", admin-only/merged "Remove comment" with Act-as, one "Restore comment" on the placeholder.
- Comment restore read-back reloads then reads `loadedComment`, else `fetchCommentSnapshot`. Community restore clears the local removal only when no Coves admin removal remains.
- Test helpers: test/test_helpers/comment_detail_harness.dart, comment_removal_fixtures.dart.

Community screen, Mod tools, Team, Reports
- Every community-level control is gated through the community session stamp: `communityViewerStateAllowed({loadedUnderSessionKey, authority})` in lib/services/community_gate.dart. The community screen always sends its own `getCommunity`, hides viewer state at once on session change and discards stale reads.
- Widget locations are mixed: chunk 07 files are flat in lib/widgets/ (community_role_badge.dart, community_ban_notice.dart, community_moderators_section.dart); 08–11 files are in lib/widgets/community/.
- `loadCommunityModerators` returns null on failure; failure shows nothing (web parity). The About roster uses `_moderatorsGeneration` to drop superseded reads and is re-read on return from Mod tools.
- `NotificationView.rootPost` is nullable (communityInvitation rows lack it). `notificationRoute`: communityReport → `/community/<did>/mod-tools?section=reports`; invitation → `/community/<did>?invitation=1`.
- Mod tools: route `/community/:identifier/mod-tools` with `key: ValueKey(identifier)` and `?section=reports`. A `CustomScrollView`, one sliver per section in PRD order (Banned accounts, Team, Reports), `center:` on Reports when opened with section=reports. Each section has its own key `ValueKey((SectionType, (did, sessionStamp)))`. Lists use `CursorPaginationController` with a "Load more" footer. Sections take `onCapabilitiesStale` and re-read the community on Forbidden.
- Banned accounts gates "Ban an account" on `ban-account` and Unban on `unban-account` separately. Team shows for a role or any of grant-role/remove-role/transfer-ownership; pending invitations are read only with grant-role.
- The community screen's Mod tools button awaits the push and re-reads on return (go_router 18 `go` to the same path keeps the page). After resign, Mod tools pops if it can, else goes to `/community/<did>`.
- `CommunityRestoreSheet.confirmation(...)` is the shared confirm sheet for Team. `FlutterError` contexts must not carry handles or DIDs (Sentry); use `diagnosticLabel`.
- Rows and fields in Mod tools sections need `Semantics(container: true)`; unfocus text fields before opening sheets.
- Modlog: `/modlog?community=<DID or handle>` resolves the community before reading; Mod tools AppBar "Modlog" pushes it. Restore shows only on post/comment subjects.

Testing
- go_router 18 does not reflect `context.push` in `routeInformationProvider`; assert the pushed screen or `routerDelegate.currentConfiguration`.
- Tests pumping `MaterialApp.router` must pass `theme: AppTheme.dark`. Dispose `SemanticsHandle` in the test body, not in `addTearDown`.
- Menus close on scroll (MenuAnchor); pickers inside bottom sheets are exempt.
- Stale offline adb entries can hide the emulator from Maestro; disconnect only the offline ones.

Known open behaviour (not fixed)
- System back while a post or comment options menu is open also pops post detail (seen in 06, untriaged).
- After a community removal from post detail, the author's profile list drops the post until reload (seen in 05b, removal path). A live post read after the removal now replaces the post in place (NSFW pre-merge fixes); not re-checked on a device.

### Deferred review findings

01
- `parseCommunityModerationCapabilities` and `_parseCommunityActions` return mutable sets; `viewerCommunityModeration` is a public mutable set on const result types.
- Community removal, restore and ban sheets each copy the session/PopScope/submit scaffolding of `ModerationActionSheet` (the fork dropped `Scrollable.ensureVisible` on selection); `CommunityModerationFlow` duplicates `AdminModerationFlow` retry mechanics.
- `StateConflict` re-read is returned as `currentState` but no caller uses it (unban re-reads the bans list instead).
- `CommunityRemovalCode.unknown` / `authorBanned` are accepted by `removePost`; unreachable today.
- A 2xx `removePost` body that fails to parse shows "Couldn't complete this action." though the removal landed (same as admin path).
- Preflight state is not checked against the submission's subject and kind.
- IdempotencyConflict copy is "Something went wrong. Confirm again." (web: "This request conflicted with an earlier one…").
- Test gaps: bytes counted on untrimmed text, session change during the StateConflict follow-up read, community sheet closing on session change, minor contract branches.

02
- Leaving post detail by programmatic navigation (notification, deep link, router replacement) while a restore mutation is in flight skips the `PostReplaced` broadcast (r3 Important, deferred after two fix rounds).
- `onRead` fires before the loader's `requestId` check, so an older restore re-read can be published after a newer read or a `PostWithheld` (raised in 02 r3 and 03 r2).
- Catch-up re-reads stop on supersession or a session change, but read on after the screen pops: the answer still reaches other surfaces.
- Failed role lookups are swallowed without a log.
- `ActingAuthoritySheet` `defaultAuthority.then` has no `onError`.
- Instance restore whose re-read is still moderated / not found says "Post restored" (web: stillUnavailable copy).
- `ActorRole.createdAt` is required and parsed but unused; one bad entry fails the lookup.
- A `moderatedPost` whose malformed community ref was dropped never defaults to Community.
- `getActorRoles` responses are logged in debug builds.
- "Community while null, else by selection" builder duplicated in post_community_tools.dart and post_detail_loader.dart.
- Merged Remove sheet drops input typed while the default authority is pending if it resolves to admin.
- Untested: "This post was already restored to the community." and the catch-up spinner.

03
- Reload-subject recovery after a failed removal sends `removePost` for any non-success read, including a tombstone, so the row is dropped instead of becoming a tombstone.
- `withholdRemovedPost`: a `PostGetSuccess` re-read (index lag) drops the row and reports success (branch untested); no `latest.uri == postUri` check; re-read failures not logged.
- No `assert(tombstone == null || tombstone.uri == post.uri)` on `FeedViewPost`.
- If the detail loader is gone before a restore's re-read starts, no broadcast fires and feeds keep a stale tombstone.
- A bare `PostDetailScreen` (pushed from create-post) shows a tombstone without Restore / modlog / community label.
- Detail loader ignores a matching `PostRemoved` while showing a tombstone, so Restore stays until tapped.
- Test gaps: loader `uri == widget.postUri` guard on `PostWithheld`, session checks in `withholdRemovedPost`, tombstone card session stamp and `communityDid` choice.

04
- Restore message for a focused-thread ancestor held outside the provider tree may miss a remaining removal by the other authority.
- Admin comment restore catch-up does not stop on a session change.
- `markCommentRemovedByCommunity` drops the comment's `contentLabels`.
- `CommunityModerationState.commentRemoved` is parsed strictly but read nowhere; its FormatException path is untested.
- `CommunityContentKind` overlaps `CommunityModerationKind`; preflight `state.kind` not checked against the submission.
- Admin catch-up runs up to four full thread refreshes; community restore has no lag wait.
- A late restore read-back can clear a newer community removal of the same comment.
- Untested: comment sheet copy, community restore `alreadyApplied` message.

05
- After an account switch on post detail, the previous author's `communityRemoval` notice stays visible (only the vote is refreshed).
- A whitespace-only `reason` is kept and renders an empty message line.
- No test rows for non-string, empty `reason` or empty `code`.
- Leftover RED-phase "passes against the stub too" comments in post_community_removal_test.dart:54 and post_card_community_removal_test.dart:75.
- community_removal_notice.dart uses `Icons.gavel` instead of `LucideGlyph(LucidePaths.gavel)`.
- Dropped malformed `communityRemoval` is not logged.
- removal_copy.dart doc comment "it" is ambiguous.

05b
- No test that admin-only `restore` (no `communityModeration`) offers no row on a live post.
- No test of restore after switching Act-as to Admin.

06
- Comment ban and comment removal `reloadSubject` discard the reload result; after Forbidden plus a failed refresh the comment keeps `ban-author` and the parent post is not refreshed.
- Comment ban item force-unwraps `_communityDid!` and does not re-check the gate on press.
- Sheet catch-all clears `_retryLocked` without clearing `retainedSubmission`.
- `CommunityBanState.ban` parsed strictly though unread; `expiresAt` kept as a raw string.
- Ban sheet failure text has no live region.
- `subjectHoldsRole` falls to `ModerationRecovery.clientBug` (misleading name, no behaviour effect).
- `getCommunityState(subject, {community})`: "account DID needs community" only in the doc comment.
- Test gaps: non-UTC clock for `expiresAtFrom`, ban-runner Forbidden reloader, exact 20000-byte reason.

07
- A failed re-read with a community already shown (account switch, preloaded community) sets `_communityError` but shows nothing.
- An unparseable `banExpiresAt` reads as "This ban is permanent."
- A transient `getModerators` failure hides the roster until Mod tools is visited; pull-to-refresh does not retry. After accepting an invitation (08) the About roster is not re-read.
- One malformed roster entry hides the whole moderator list.
- community_roster.dart catches `Object` and logs only `runtimeType`.
- `_ModeratorRow` `InkWell` has no `Material`; ripple painted behind the card, not clipped.
- Restored-session recovery (`restoredSessionRecoveryCount`) is not observed by the community screen.
- Single-flight `_isLoadingCommunity` makes a session switch wait for the obsolete read.
- Misplaced doc comment above `enum CommunityRole`.
- `greaterThanOrEqualTo(2)` in community_viewer_state_test.dart lets duplicate reads through; no test for an unknown role rendering no badge.
- Server strings pushed into routes without `Uri.encodeComponent` (`/profile/${row.profileActor}`, `/community/$communityDid/mod-tools`).
- One `getProfile` per roster entry with no cap (web batches).
- `getCommunity` responses (public route) log `viewer.banReason` and `viewer.invitation` in debug builds.
- Bridged check uses `originUrl != null` without `isNotEmpty`; `_usable` does not trim.
- Unknown roster role shows no label (web shows the raw role); owner slot keeps the server's role; `_loadCommunity` catch does not call `_reportUnexpected`.

08
- `InvitationView` / `ViewerInvitationsResponse` parse is stricter than answering needs and drops items without a log.
- `RosterMutationResult.fromJson` is strict: a 200 missing `subject`/`version` shows "Couldn't complete this action." after a landed accept.
- A 429 on accept or decline shows "You have reached the removal limit for now."
- A null `viewer` suppresses the `?invitation=1` notice.
- Forbidden closes the banner without re-reading the community; a Forbidden preflight list read is also treated as closed.
- A refresh that drops `viewer.invitation` replaces a specific closing message.
- `notificationRoute` treats `rootPost == null` as an invitation instead of switching on `reason`.
- `_InvitationAnswerState` uses independent flags instead of a sealed state.
- InviteeHasRole / NotModerator / Banned leave Accept enabled.
- Banner has no expiry line and no Cancel (not in PRD).
- Unreachable `?? 'Someone'` / `?? 'a community'` fallbacks in the notification row.

09
- Unban after an ambiguous failure sends a fresh state read and key instead of `retry()`.
- An unparseable ban `expiresAt` renders "Permanent"; a response without `bans` reads as "No banned accounts."
- DID detection is `startsWith('did:')` only; non-400 lookup failures show "Moderation is temporarily unavailable."
- `_unban` casts `as CommunityFlowSucceeded`; manual `CommunityBan` rebuild; repeated `_isCurrentSession`.
- mod_tools_bans_list_test.dart duplicates harness row helpers.
- Untested: unban failure path in the widget, handle lookup 404/500, Forbidden list copy, list-failure Retry, next-page failure snackbar.

10
- After an ambiguous inline invite failure, Invite/Send stay enabled and send a fresh key.
- Offer ownership success clears the admin's typed offer field; inline invite Retry success clears text typed after the failure.
- An invite or offer that succeeds while the pending-invitations read is in flight is dropped; `_loadInvitations` has no generation counter.
- A `StateConflict` roster re-read can land after a later successful Remove and restore the removed moderator (`_rosterGeneration` not bumped on success).
- `_invite` has no try/finally; a non-ApiException leaves `_inviting` true.
- `flow.retry()` returning null clears the error or closes the sheet silently.
- One transient `getProfile` failure shows the DID for the section's lifetime; that `debugPrint` lacks the `kDebugMode` guard.
- `teamMessage` falls through to generic copy for `invalidSubject`/`subjectNotFound`/`stateConflict`/`idempotencyConflict`.
- `_addInvitation` looks up the handle even without grant-role; team tests repeat `_mockPlatform`/`_finish`.
- `CommunityRosterState.roster` is parsed strictly but only `version` is read.
- `CommunityTeamInvitationSubmission.ownership: bool` selects the procedure.
- Malformed pending invitations dropped without a debug log.
- Untested: instance admin without transfer-ownership; inline invite error not a live region.

11
- Reports section duplicates Banned accounts section helpers and branches; queue comment removal duplicates `comment_card.dart` `_prepareCommunityRemoval`; report and invitation notification rows are near copies.
- A bad embedded post/comment view drops the whole queue entry (all failing reads as "No open reports."); in debug builds constructor asserts fail the page; `reportCount < 1` not rejected.
- Skipped queue entries are not logged.
- Dismiss `onResult` `_ => null` wildcard closes the sheet silently and forks error mapping.
- Dismiss Forbidden detected only by `errorCode == 'Forbidden'`, not `statusCode == 403`.
- Dismiss SubjectNotFound/InvalidSubject shows "Showing the latest version." but keeps the sheet open and does not refresh.
- Empty queue with a failed next page shows a bare "Retry".
- `_item` checks `!comment.isDeleted` instead of `isTombstoned`.
- `onUnexpectedError` only prints in debug; not sent to Sentry.
- `listReports`, `dismissReports`, `listBans` do not set `redactParseErrorDetail: true`.
- Abstract `int? expectedVersion` on base `CommunitySubmission` is read only by a test.
- `subjectType`, `postState`, `commentState` are raw strings.
- Remove uses the view URI while Dismiss uses `entry.subject`; no check they match.
- `dismissedCount == 0` still says "Reports dismissed."
- Untested: next-page Retry tap, Forbidden next page, comment removal failure from the queue, section order when scrolling up from a notification-opened Reports.

12
- Resolved community is not seeded into `_communityHandles`: a second `getCommunity`, and headlines show the raw DID until it answers.
- `ModlogScreen` reads `community` only in `initState` with no key; a `go` to `/modlog?community=B` keeps the old filter.
- A permanent community lookup failure leaves only Retry; the filter chip reads "Community" with no clear.
- `_resolveCommunity` catch comment says a failed lookup "never shows the DID"; headlines now fall back to it.
- Failed handle lookups stay cached as null; pull-to-refresh does not retry them.
- Role parsing duplicates `_parseRole` in community.dart; DID pattern duplicated in moderation_copy.dart.
- Mod tools `handle ?? did` does not guard an empty handle.
- Test gaps: community-DID headline fallback, `_resolveCommunityLink` success generation check, Modlog button hidden without role/actions.

### Device checks still needed before merge to main

- 01: non-admin moderator remove/restore never device-checked (no non-admin moderator signed in).
- 06: SubjectHoldsRole message not device-checked.
- 07: banned-viewer notice and bridged "Moderated on" note not checked.
- 08: invitation banner Accept/Decline, ownership-offer wording and the communityInvitation notification row; needs an invitation sent to mari from another account.
- 09: Load more and the DID input of "Ban an account" not exercised.
- 10: Remove moderator and Offer ownership not confirmed on device; non-admin moderator flows (Resign) unchecked.
- 11: Load more in Reports not exercised.
- 12: ownership-transferred and adminActing modlog rows host-tested only.

### Release prerequisites and local state

- Production Caddy must route `social.coves.community.*` and `social.coves.moderation.getCommunityState` to the AppView.
- Known backend issue Q12: Restore after a Coves admin removal in a hosted community defaults Act-as to Community. Mobile matches web.
- Fixture state left on the local stack: pending moderator invite to lcm22662 (expires 2026-12-20); bob has a ban in force in c-lcmods56659; another account's report on the LC02 comment is still open. Fixture community: c-lcmods56659.coves.social ("Live check moderators").
- Maestro flows added: g7–g9 and g10–g18 (standalone; fire the c-lcmods56659 community deep link first, see each header).

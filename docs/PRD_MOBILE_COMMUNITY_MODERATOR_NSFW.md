# PRD: Mobile community moderator NSFW marking

Repo: coves-mobile. Status: chunk list approved by Bretton 2026-12-09 (mirror web).
Branch: `prd/prd_mobile_community_moderator_nsfw` at cac4f31, cut from `prd/prd_mobile_community_moderators` (community moderator tools, built, unmerged; see `docs/PRD_MOBILE_COMMUNITY_MODERATORS.md` and its implementation notes).
Spec: coves `origin/main` `docs/PRD_COMMUNITY_MODERATOR_NSFW.md` (§ 4.4–4.9, § 6 Mobile), `docs/MODERATION.md`, lexicons under `internal/atproto/lexicon/social/coves/community/` (`labelContent`, `retractContentLabel`, `appealContentLabel`, `denyAppeal`, `listReports`, `post/defs`, `comment/defs`), `notification/defs.json`, `moderation/listActions.json`, `moderation/getCommunityState.json`.
Web standard: coves-frontend `origin/main` 19485e6d (squash of web chunks 37064cb7, c487f335, 85a09e58, 85885bb3, 7e663325), `docs/PRD_COMMUNITY_MODERATOR_NSFW_WEB.md`, strings in `src/lib/app/state/i18n/en.json`. Where this PRD is silent, web behavior and copy are the standard.

## 1. What mobile has today

Audited on cac4f31.

| Piece | Mobile |
|---|---|
| Admin Mark NSFW / Remove NSFW label on posts and comments | Yes, with reason sheet: `post_admin_tools.dart` (`PostAdminTool.markNsfw`, `removeNsfwLabel`), `comment_card.dart`; `AdminModerationFlow` calls `social.coves.moderation.labelContent` / `retractContentLabel` |
| Community remove / restore / ban with Act-as | Yes: `CommunityModerationFlow`, `ActingAuthoritySheet`, `post_community_tools.dart`, `community_removal_sheet.dart`, `community_restore_sheet.dart` (`CommunityRestoreSheet.confirmation`) |
| `viewer.communityModeration` tokens | `remove`, `restore`, `ban-author` only (`CommunityModerationCapability`); `label` and `retract-label` are dropped |
| "Labeled by community moderators." line and ! sheet | Yes (`label_attribution.dart`). Copy says "The community moderators marked this NSFW. Only they can remove the label." No community name; Appeal is offered only for an instance label (`createLabelAppeal` → `com.atproto.moderation.createReport`) |
| Report queue | Mod tools Reports section (`community_reports_section.dart`). `ReportQueueEntry` ignores `entryType` and `appeal`: an appeal entry (`reasons: []`, `reportCount: 0`) parses as a "0 reports" row whose Dismiss sends `dismissReports` for the subject's real reports |
| `communityReport` notification row | "N open reports in !community" (`notification_community_report_row.dart`) |
| `contentLabeled` / `appealResolved` rows | Instance copy only: "Coves moderation marked your post NSFW", "Your appeal was granted/denied" (`notification_moderation_row.dart`). `labelScope` and `community` are not parsed, so a community mark reads as Coves moderation |
| Modlog | Parses `label` / `retract-label` and has headline copy ("marked a post NSFW"); action filter offers only All / Removals / Restores; no copy for actorless system entries after a comment moved (`reasonSubjectMoved`) |
| Community client methods | None for `labelContent`, `retractContentLabel`, `appealContentLabel`, `denyAppeal` under `social.coves.community.*` |

## 2. Decisions

Carried from the backend PRD § 9 (Bretton 2026-12-05), not reopened: the mark is a record in the community repo; appeals go to the community's own moderators through their queue, admins act through the same queue; the author is notified on a mark and on an appeal outcome, not on a retraction; community marks are in the public community modlog; posts and comments both.

Carried from web (Bretton 2026-12-07):

1. Notification rows for community marks and appeal outcomes name the community, not the moderator. `moderator`, when sent, is not shown.
2. Grant on a queue appeal opens the community "Remove NSFW label" confirmation (the one the menu uses). Deny is an inline button like Dismiss: no sheet, inline error, and Retry after a temporary failure resends the same idempotency key. `denyAppeal` takes no message.
3. An appeal entry names the subject view's author as the appellant, falling back to the DID when the view is absent or names someone else. It shows the appellant's reason quoted and an "Appeal" badge in place of report reasons and count.
4. A queue entry whose `entryType` is neither `report` nor `appeal`, or an `appeal` entry with no `appeal` object, is not rendered. A missing `entryType` reads as `report`.
5. "Remove NSFW label" is the retraction wording for both community and Coves marks; sheet titles and snackbars say "community" or "Coves" where they differ.
6. All appeals of a community mark go to this server. A remote community (its `origin` is not `EnvironmentConfig.communityHandleDomain`) shows the home-instance line instead of Appeal; otherwise Appeal is offered.
7. Community-only "Mark NSFW" is one tap with no confirm step. Admins who also moderate keep the Act-as choice.
8. The moderators' "N open reports" reads "N items to review".

Mobile-specific, following the moderator build: capabilities come only from the server (`viewer.communityModeration`), gated by the existing session stamp; Act-as default as in the moderators PRD decision 3; menus close on scroll, bottom sheets are exempt.

## 3. Requirements

- **N1 Queue appeal entries** (backend § 4.7 Queue/Grant/Deny; decisions 2–4, 8). The Reports section renders `entryType: appeal` entries with the subject preview, "Appeal" badge, "Appealed by <appellant>", filed time and the quoted reason. Grant opens the community retract confirmation (`retractContentLabel` with `getCommunityState` → `expectedVersion`); on success or `alreadyApplied` the entry leaves the queue. Deny calls `social.coves.community.denyAppeal {appealId, idempotencyKey}`; `AppealAlreadyResolved` and success both drop the entry; `ModerationUnavailable` and network failures keep it with Retry on the same key; `Forbidden` says access was lost; Grant is disabled while a Deny is in flight or failed. Report entries keep Remove and Dismiss. The `communityReport` row reads "N items to review in !community".
- **N2 Mark and remove the mark from menus** (backend § 4.4, § 4.5; § 6 bullet 1; decisions 5, 7). Post card menu, post detail menu and comment menu offer "Mark NSFW" for `label` and "Remove NSFW label" for `retract-label` in `viewer.communityModeration`. Community-only Mark NSFW sends `social.coves.community.labelContent {subject, cid, labelValue: nsfw, expectedVersion, idempotencyKey}` at once with the `cid` of the shown item; a refusal opens the label sheet showing it, with Retry resending the same submission. When the admin tool is also listed, one row opens the Act-as choice. Remove NSFW label opens the community retract confirmation. Errors: `ContentChanged` (re-read the item and show the current version in place before any confirmation can send its cid; if the re-read fails, say so and offer no confirmation or same-key Retry until a re-read succeeds), `SubjectRemoved`, `RateLimitExceeded` (label limit copy, not the removal copy), `UnsupportedLabel`, `PostNotFound` / `CommentNotFound`, plus the shared `StateConflict`, `IdempotencyConflict`, `ModerationUnavailable`, `Forbidden`. The item re-reads and updates in place after a settled action.
- **N3 The ! sheet for a community mark** (backend § 4.7 Request; § 6 bullet 3; decision 6). The sheet names the community whose mark it is ("Moderators of !c marked this NSFW."), resolving it from the label source's `scope.communityDid` (the shown community when it matches, else `getCommunity`). The author of a mark from a community hosted here sees Appeal, which sends `social.coves.community.appealContentLabel {subject: strongRef, reason?}`; errors `NoActiveLabel`, `NotSubjectAuthor`, `NotAppealable`, `SubjectChanged`, `AppealAlreadyOpen`, `AlreadyAppealed`, `InvalidRequest` each get their message. A remote community's mark shows "!c is moderated on its home instance, <origin>. Its moderators there decide appeals of this label." and no Appeal. The instance appeal is unchanged.
- **N4 Notification rows** (backend § 4.9; decision 1). `contentLabeled` and `appealResolved` parse `labelScope` (`instance`, `community`; absent = instance; anything else drops the row) and, for community rows, `community` (required). Community rows read "Moderators of !c marked your post NSFW", "Moderators of !c granted your appeal" / "… denied your appeal" with the existing detail lines. Instance rows keep their copy.
- **N5 Modlog** (backend § 4.8). With a community filter set, the action filter adds "NSFW labels" (`label`) and "NSFW label removals" (`retract-label`); clearing the community drops a label action filter, since `listActions` rejects it without one. Community label rows use the existing headlines; actorless entries with `reasonSubjectMoved` read "A community's NSFW label on a post took effect again" / "… stopped applying".

Every community action keeps the moderator build's pattern: `moderation.getCommunityState` → one procedure with `expectedVersion` and an idempotency key reused only on retry. Every new private procedure path is added to `_privateCommunityModerationPaths` in `lib/services/log_redaction.dart`; `appealContentLabel` carries free-text reason like `createReport`.

## 4. Chunks

1. **Report queue appeal entries** (N1). Adds the community retract client method, submission and confirmation sheet that chunk 2 reuses, and `denyAppeal`.
2. **Post and comment menus** (N2). Depends on 1.
3. **The ! sheet for a community mark** (N3).
4. **Notification rows for community marks and appeal outcomes** (N4).
5. **Public modlog community label entries and filters** (N5).

Chunks 3, 4 and 5 are independent of each other and of 1–2.

## 5. Out of scope

Deferred on web and here: retracting a mark from a removed post's tombstone; concealment of a granted appeal row while an instance label survives; notifying the author on retraction; cross-server appeal forwarding for remote communities; a pending indicator on the one-tap mark; the modlog subtitle. Also: backend changes, Tidepool, lexicon publishing. (Appeal from the `contentLabeled` notification row was first out of scope here and shipped in `93edcbb`.)

## 6. Testing and release

- Host tests per chunk (`/tdd` unit = pure Dart in `test/`, integration = widget tests in `test/`).
- Emulator checks on the local stack (`c-lcmods56659`, "Live check moderators"): mari is instance admin and owner there, so every mari action shows Act-as; choose Community. Mark and remove the mark on a post and a comment, Grant and Deny an appeal from the queue, the ! sheet and Appeal as the author (an account other than mari and bob, who is banned there), the community notification rows, the modlog label filters. Community-only one-tap Mark NSFW, "N items to review" counting appeals and non-admin moderator flows need a non-admin moderator account: `device: pending-morning` unless one is set up (the pending invite to lcm22662 can be accepted for this).
- Release: the AppView that serves `appeal` entries (coves main 31920090) must not reach users of a mobile build with the moderators' Reports section unless chunk 1 is in that build. Mobile `main` (no Reports section) is unaffected by the queue, but it already shows a community `contentLabeled` row as "Coves moderation marked your post NSFW"; chunk 4 fixes that.
- `/second-opinion` before merge; push to Tangled and GitHub.

## Implementation notes

Built by `/prd-loop` on `prd/prd_mobile_community_moderator_nsfw`, branched from `cac4f31` (`prd/prd_mobile_community_moderators` with main merged in). Merge gate on `5390525`: `flutter analyze` clean, 6526 tests pass, `dart format` clean on changed files (excluding Bretton's unformatted `community_bans_section.dart`, `community_team_section.dart`, `mod_tools_section.dart`).

### Chunks

- 01 Report queue appeal entries: `952f858`
- 02 Post and comment menus, Mark NSFW / Remove NSFW label: `354c288`
- 03 The ! sheet for a community mark and its Appeal: `9eb51a2`
- 04 Notification rows for community marks and appeal outcomes: `2ac0029`
- 05 Public modlog community label entries and filters: `5390525`
- Bretton's Mod tools polish `2eaa42e`, merged in `13288e4`; appeal entries restyled to match in `4bc2218`.
- Follow-ups `93edcbb`: Appeal on `contentLabeled` notification rows for a live, non-remote subject; both ! label sheets in the Mod tools sheet style (`showModerationSheet`); placeholder `StateConflict` falls back to the confirm-again copy; web's copy for actorless moved-removal modlog rows.
- Pre-merge review fixes (the 12 Important findings of the `/second-opinion` on `596e7ff`): per-account unban flows that retry with the retained key and re-read bans on `StateConflict`; Invite disabled while Retry is up; invitation and roster reads guarded by generations; Mod tools read errors sent to Sentry; a live post read after a removal replaces the post instead of removing it; an account switch drops the author-only `communityRemoval`; `PostNotFound` / `CommentNotFound` / `SubjectRemoved` reload the subject and close (Reports Dismiss too); a failed catch-up re-read throws instead of returning the stale read, and catch-up stops on supersession or session change; moderation lists throw on a missing top-level array, keep entries with a bad preview and log dropped-entry counts; `community.get` logs metadata only; the redaction test covers every private path.

### Code facts

- Client methods for community procedures are named apart from the instance ones (`CovesApiService.labelContent` / `retractContentLabel` are `social.coves.moderation.*`): `labelCommunityContent`, `retractCommunityContentLabel` (no `cid`, labelValue `nsfw`), `denyCommunityAppeal`, `appealCommunityContentLabel({subject, reason})` → `CommunityLabelAppealResult`.
- Every community procedure and private read is listed by exact path in `_privateCommunityModerationPaths` (`lib/services/log_redaction.dart`); `social.coves.community.appealContentLabel` carries a free-text reason. `social.coves.community.get` is listed too, because its authenticated `viewer` carries `banReason` and `invitation`.
- `CommunityModerationFlow`: `submitLabel(subject:, cid:)` → `CommunityFlowLabelApplied`; `submitLabelRetraction(subject:)` reads state, sends at that version and re-reads after `StateConflict` → `CommunityFlowLabelRetracted`; `submitAppealDenial(appealId:)` is versionless → `CommunityFlowAppealDenied` / `CommunityFlowAppealAlreadyDecided`. All go through `_send`, so `retry()` resends the same key. `communityFailureDecision` throws `ArgumentError` for any success result; handle success before calling it.
- `labelCommunityContent` takes the strongRef `cid` the moderator viewed, never `getCommunityState`'s current subject; after `ContentChanged` the re-read item's cid replaces it. `EditedVersionHold` (`lib/widgets/moderation/edited_version_hold.dart`, per widget State) holds a ContentChanged subject until a re-read succeeds.
- Settled outcomes for every community label action: applied, `alreadyApplied`, and applied-but-refresh-failed ("… marked NSFW, but the view could not refresh." / "NSFW label removed, but the view could not refresh."); all three are committed.
- `RateLimitExceeded` on label/retract is the label budget (60/moderator/hour, 300/community/hour). `ModerationError.labelMessage` gives "You have reached the NSFW label limit for now. Try again later." and community ContentChanged copy; label surfaces use it. The flow retains label and appeal-denial submissions on 429 so Retry reuses the key; other submissions drop it. `ModerationErrorCode.subjectRemoved` is community-only.
- `lib/widgets/moderation/community_label_action.dart` (`prepareCommunityLabel`, `runCommunityLabelOneTap` with a per-subject in-flight set, `runLabelChoosingAuthority`) is shared by posts and comments. `CommunityRestoreSheet.label(...)` / `.labelRetraction(contentKind:, ...)` are the community confirm sheets. Admin label sheets are titled "Mark post NSFW" / "Remove comment NSFW label" etc. with "… retracted." snackbars.
- Comments re-read individually through `CommentsProvider.fetchCommentSnapshot` + `replaceServedComment`; a comment's community DID comes from `parentPost.community.did`.
- ! sheet: `lib/models/label_attribution.dart` has `communityLabelSourceDid(contentLabels)`, `isCommunityLabelAppealEligible(...)`, `isRemoteCommunityOrigin(origin, localDomain:)`. Remote means `CommunityRef.origin` / `CommunityView.origin` differs from `EnvironmentConfig.current.communityHandleDomain` (`coves.social` on the local stack too); a missing origin counts as hosted here. `LabelAttributionLines(community: CommunityRef?)`. Community lookups use a per-DID success cache; widget tests call `clearCommunityLabelSourceCache()` in `setUp`.
- Notifications: `NotificationLabelScope {instance, community}` and `NotificationView.labelScope`; community label rows carry `NotificationView.community`. `notificationCommunityMention(notification, {required bool forDisplay})` in `lib/utils/moderation_notification_copy.dart` gives "!name@instance" (U+2060 after "!" for display).
- Modlog: `ModerationReason.subjectMoved` ("Moved between communities", not in `removalReasons`); `moderationSubjectMovedHeadline` in `lib/utils/moderation_copy.dart`; the action filter's width is capped next to a community filter.
- UI style follows Bretton's Mod tools polish: open moderation sheets with `showModerationSheet`; sheets with inputs use `ModerationSheetFrame(headerBuilder:, body:)`; sheet internals follow `CommunityRestoreSheet` / `ModerationActionSheet`; Mod tools lists use the `mod_tools_section.dart` primitives (`ModToolsPanel`, `ModToolsItemCard`, `ModToolsBadge`, `ModToolsEmptyState`, `ModToolsInlineError`, `modToolsActionButtonStyle`, `modToolsOutlinedButtonStyle`); item previews are a tappable inset card with a coloured left stripe like `_QueueSubject`; Mod tools screens with inputs wrap in `KeyboardDismissScope`. Reports queue action order is Dismiss/Remove and Deny/Grant.
- Copy source: coves-frontend `en.json` keys `moderation.communityAction.label`, `.retractLabel`, `moderation.labelAttribution.communityAppeal`, `community.reports.appeal`, `routes.notifications.moderation.community*`, `modlog.filters.labels` / `labelRemovals`, `routes.modlog.verb.labelMoved` / `retractLabelMoved`.

### Deferred and open

- Out of scope by decision: notify on retraction.

### Device checks not yet run

All `device: pending-morning`: the emulator was signed out, and for 05 the local backend rate-limited guest reads. Fixture is `c-lcmods56659` on the local stack (mari is admin + owner, so Act-as always shows; choose Community; bob is banned there; a pending moderator invite to lcm22662 expires 2026-12-20).

- 01: appeal Grant/Deny in Reports and the "N items to review" notification (needs an lcm22662 appeal).
- 02: Mark NSFW / Remove NSFW label via Act-as Community on a post and a comment in `c-lcmods56659`.
- 03: the ! sheet as the author (community copy + Appeal) and as mari (no Appeal).
- 04: community notification titles as the author.
- 05: run `.maestro/d12_modlog_community_labels.yaml` and `.maestro/d6_modlog_guest.yaml`.

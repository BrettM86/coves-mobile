# PRD: Reply composer redesign (mobile)

Status: implemented on `prd/prd_reply_composer_redesign`. The device checklist below covers the remaining acceptance checks. Original line references use main `9ee5499`.

## Problem

The reply screen (`lib/screens/compose/reply_screen.dart`) puts the parent and the editor in one `SingleChildScrollView`. It jumps to the bottom when the keyboard opens, so a long parent scrolls out of view while the user writes. To check what they're replying to, the user has to scroll the whole screen and lose their place in the editor.

Users also can't see further up the thread without leaving the composer. To reread or copy an earlier comment they have to close the reply, find it in the thread, and come back.

The bar above the keyboard has an `@` button (`reply_screen.dart:1018-1033`) that only shows a "coming soon" banner (`:568-600`), and its formatting buttons scroll in the narrow gap between the `@` and image buttons and Send. The image button works (images landed in `bdbb244`).

The context preview is selectable since `49c042d`/`cabc8f3`, but it sits in the same scroll view as the editor, and its selection region owns an ordinary focusable `FocusNode`, so a long-press to select moves focus off the editor.

## Decisions (user, 2026-10-29)

1. **Two panes.** A context pane (the parent, plus earlier comments on demand) and the editor scroll independently, with a drag handle between them.
2. **Earlier comments stay in the composer.** Shown from data the opening screen already has. No network fetch.
3. **Quote from the context.** Selecting text in the context pane offers "Quote in reply", which inserts it as a blockquote.
4. **Header:** Cancel on the left, a Reply pill on the right, and no title or author name. The author row below already names them. The Reply pill uses dark text on coral (`AppColors.background` on `AppColors.primary`), which passes 4.5:1 contrast. The old light-on-coral Send pill doesn't.
5. **Send moves to the header.** The bar above the keyboard holds formatting, images and Hide keyboard.
6. **No `@` button.** Typed mentions already color live. Type-ahead suggestions, when they are built, go in a strip above the bar.
7. **Image button is pinned at the left of the bar,** with a divider after it. The formatting buttons scroll to its right. Images are built by `docs/PRD_IMAGES_MOBILE.md` (chunk 4: attachment strip, alt text, reply embeds). This PRD only places them.
8. **Author names on the reply screen:** display name, falling back to the handle when there is none. **Reply screen only.** Thread comment cards keep showing `@handle` for now.
9. **No post-title row** in the context pane when replying to a comment. A reply to a post shows the title, because the post is the content being replied to.
10. **Timing (2026-12-04 baseline):** every prerequisite was on main: composer formatting (`878f33a`), comment edit (`943e20c`, edit mode), images (`bdbb244`), selectable reply context (`49c042d`) and selectable text (`cabc8f3`). The build started on `prd/prd_reply_composer_redesign` off main `9ee5499`. The NSFW switch was integrated later in the header (decision 19).
11. **Hide keyboard (user, 2026-10-30):** a chevron-down button pinned at the right of the bar. iPhone has no system way to close a multiline keyboard.
12. **Removed comments only (user, 2026-10-30):** tombstoned ancestors get a placeholder row. Blocked authors render as normal comments, as they do in the thread.
13. **Landscape is supported (user, 2026-10-30).** The context pane gives way to the editor when space runs out.
14. **Edit mode (user, 2026-10-30):** a context-free editor, Save in the header, no context pane and no Read state.
15. **Quote into a code block (user, 2026-10-30):** the quoted text stays in the code block at the caret, as code lines with no quote facet. A real quote block can't sit inside a code block, because the quote is always the outer block (`docs/PRD_COMPOSER_FORMATTING.md:186`).
16. **Copy of revealed spoilers (user, 2026-12-05):** Copy on the reply screen follows the app-wide rule (`PRD_SELECTABLE_TEXT.md` Behaviour 6): revealed spoilers copy as their real text, unrevealed ones as placeholders. Quote in reply never includes spoiler text, revealed or not.
17. **Edit mode title (user, 2026-12-05):** edit mode keeps the "Edit comment" title, with Cancel and Save.
18. **Comment images (user, 2026-12-05):** the parent as proposed (a "1 image" / "N images" label in Peek, images rendered as in `CommentCard` in Split and Read, the handle shown whenever there are images). An expanded earlier comment shows its images, as in the thread; collapsed one-line ancestor rows stay text only.
19. **NSFW switch (updated 2026-12-19):** keep it visible in the header in every state, outside the writing area.

## Layout

From top to bottom:

1. **Header** (52dp at normal text size): Cancel, NSFW switch, Reply pill.
2. **Context pane:** its own scroll view.
3. **Drag handle** (48dp): a directional chevron on the divider. Tap to expand or collapse the conversation, or drag to resize.
4. **Editor:** the `FacetTextField`, with its own scroll.
5. **Attachment strip:** only while images are attached and the editor shows (images PRD).
6. **Formatting bar** (48dp): only while the editor has focus.
7. **Keyboard.**

The screen keeps manual keyboard-inset tracking (`resizeToAvoidBottomInset: false`, margin from `viewInsets`). That tracking and the safe-area spacing live in `_ReplyToolbar` today (`reply_screen.dart:962-1013`, `:1102-1144`) and move to the screen, because they must outlive the bar: the screen gets its own `WidgetsBindingObserver` inset and safe-area notifiers in place of today's `didChangeMetrics` body (see Removed). The panes share the space between the header and the bar.

**Reply pill:**
- Enabled: Coastal `onPrimary` on `primary`.
- Disabled: `textSecondary` on `recessed`.
- Submitting: the spinner replaces the text. Cancel becomes Close because leaving does not stop the send. Screen readers announce Sending comment or Saving comment.
- Semantic label: stays "Send comment"; enabled state and tap are restated on the `Semantics` node as today (`excludeSemantics`, `:1055-1062`). The visible text changes from "Send" to "Reply", so update every test that finds the text "Send": `test/screens/reply_screen_test.dart`, `reply_screen_sign_in_again_test.dart`, `reply_screen_images_test.dart`, `focused_thread_screen_auth_change_test.dart`, `test/screens/compose/reply_screen_formatting_drafts_test.dart:301`, both harnesses (`test/screens/compose/reply_screen_test_harness.dart:199-212`, `test/test_helpers/reply_screen_harness.dart:170-178`, shared by about ten test files), `integration_test/reply_image_test.dart:310`, and `reply_screen_nsfw_test.dart`. The edit-mode negative check `reply_screen_edit_test.dart:103` (`find.text('Send')` absent) becomes "Reply" absent. The `.maestro` flows find the pill by its "Send comment" label only (`c2_comment_reply_collapse`, `c8_moderation_read`, `e4_reply_draft`, `e8_reply_draft_system_back`, `e10_formatted_comment`, `e11_edit_comment`, `e11_reply_image`), so they need no text change, but they must be re-run because the pill moves to the header.

**When space runs out,** in order:
1. The editor's 3-line minimum always wins.
2. Split takes 60% of the available height, clamped by that minimum.
3. Peek is capped at 40% of the available height, so its 4 lines can scroll inside the pane.
4. Drop the handle before the author row. If even the author row cannot fit, hide the context pane until the keyboard closes or the window grows.
5. If the editor's 3-line minimum still doesn't fit with the pane hidden (landscape, text scale 2.0, an attachment strip of 96dp plus a 104dp preparing tile, an open heading strip), the editor keeps 3 lines and the content above the bar scrolls as one column. Nothing else hides. (Review finding, 2026-12-04; the 3-line rule could not otherwise hold.)

"Available height" excludes the header, handle, bar, attachment strip, heading strip, keyboard and safe areas.

## States

### Peek (the default on open)

- The context pane shows the parent's author row, then the parent's text in `RichTextRenderer` `maxLines: 4` mode with a bottom fade.
- The fade shows only when the text overflows (`TextPainter.didExceedMaxLines`). A parent that fits shows in full.
- Tapping the clamped parent goes to Split, unless the tap lands on a link, mention or spoiler, which keeps its own action. Dragging the handle down or tapping it also goes to Split.
- The handle hides when there's nothing more to show: a parent whose text fits, with no media, and no ancestors. Media Peek leaves out (comment images, a post embed) counts as more to show.
- **Comment images in Peek** (decision 18): a parent comment with images shows a one-line media label under its text ("1 image", "N images"), and an image-only comment shows only that label. Split and Read render the comment's images as `CommentCard` does (placed images and `NativeImageGallery`, `comment_card.dart:179-183`, `:388-407`). An expanded earlier comment shows its images the same way; collapsed ancestor rows stay text only.
- The editor gets the rest of the space.
- No auto-scroll to the bottom on open. The screen starts in Peek and focuses the editor when the route finishes opening.

### Split

- The context pane takes the Split height and scrolls internally.
- It shows the earlier comments (if expanded) and the parent in full.
- On entering Split, the top of the parent aligns with the top of the pane. If earlier comments were just expanded, the nearest ancestor shows instead.
- Expanding a row above the viewport keeps the visible content anchored.
- The editor keeps at least 3 lines visible and scrolls itself to keep the caret in view. A handle resize must bring the caret into view explicitly, since `EditableText` only does this for inset changes.
- Dragging the handle up, or tapping it, goes back to Peek, and the context scroll resets to the top.
- A second tap on "N earlier" in Split collapses the earlier comments and stays in Split.
- The handle snaps on release: to the nearer state at the midpoint, or in the fling direction above 300 dp/s. No free-resize positions are kept.
- If the keyboard closes during a drag, the drag cancels and the screen enters Read.

### Read (keyboard down)

- **Entry:** Hide keyboard enters Read immediately. For system dismissal, `FacetTextField` unfocuses the editor and calls `onKeyboardDismissed` while the app is resumed. On Android 11 and later, `MainActivity` reports when the IME starts hiding so the draft strip can appear before the inset drops. A positive inset falling to zero is the fallback and the dismissal signal on other platforms. Focus loss alone never enters Read.
- **Not Read:** the entrance animation, backgrounding the app, Cancel, submit, the auth-change pop, a pushed route, and a focus change to a picker or alt-text sheet. If the user resumes writing during keyboard dismissal, wait until the old keyboard closes to refocus.
- **Hardware or floating keyboards:** the inset stays 0, so Hide keyboard is the way in.
- When it enters, the editor collapses to a draft strip at the bottom: "Your reply", "Keep writing", and the first 2 lines of the draft with inline formatting (`controller.buildTextSpan`). With an empty draft it reads "Write a reply". With only images, "Your reply" and the image count ("1 image", "N images"); with text and images, the text lines followed by the count. Headings in the strip render at body size and code blocks without their block styling, so 2 lines stay 2 lines.
- The `FacetTextField` stays mounted offstage at its last writing size, so its scroll position and caret survive. It is excluded from semantics and focus traversal while hidden.
- **Reply from Read with images:** a send that fails an image upload leaves Read and restores the earlier state, so the strip shows the failed tile and its Retry, which today is why `_handleSubmit` skips the failure SnackBar while the screen is open (`reply_screen.dart:487-497`).
- The context pane takes the rest of the screen and shows the parent in full, whichever state came before. The handle, bar and attachment strip are hidden.
- Tapping the strip focuses the editor, opens the keyboard, and restores the caret and the earlier Peek or Split. The editor slides up with the keyboard animation.
- Tapping "N earlier" in Read expands in place, stays in Read, and makes Split the state to restore.
- Scrolling or tapping in the context pane doesn't reopen the editor, and the context pane keeps its scroll position.
- Ancestor expansion persists across Peek, Split and Read. A second tap on "N earlier" collapses it.

### Reply to a post

The context is the post itself, and there is no "earlier" control.
- **Peek:** the author row, the title, and the body clamped to 4 lines. It follows `PostCard`'s rules: the same conceal state for sensitive posts, and a title that repeats the embedded Bluesky post stays hidden. A post with no title or text shows a one-line media label ("Image", "N images", "Video", "Link", "Bluesky post"). The handle stays visible when the post has an embed.
- **Split and Read:** the full post, rendered as `PostCard` is today (`showFullText`, embed, no actions), plus the author label option under Names.
- **Reveal state:** a sensitive post's reveal lives on the screen rather than in `PostCard` (today `_PostCardState._revealedUri`, `post_card.dart:98-146`), so it survives moving between states. `PostCard` gains controlled reveal parameters for this, off by default. Concealed text can't be selected or quoted.
- **Spoiler reveal across states:** Peek renders `RichTextRenderer` in compact mode and Split/Read in block mode, and `_revealedSpoilers` lives in the renderer's state, so a revealed spoiler would re-conceal on a state change. The reveal set lives on the screen too, passed to the renderer, for both comments and posts.

## Earlier comments

- **Data:** the reply screen receives the ancestor chain, root first, excluding the comment being replied to, from its caller. It doesn't fetch. `ReplyScreen` takes `ancestors` (default empty). The chain may be partial or empty, and then the control shows fewer or none.
- **Chains by entry point:**
  - `PostDetailScreen` comment reply: `CommentThread`'s `ancestors` for that comment. `onCommentTap` gains an `ancestors` argument and passes `ancestors`, not `childAncestors` (`comment_thread.dart:134`), or the comment lists itself. Update `comment_thread.dart:78` (the field) and `:185` (the call), the `_CommentItem` field (`post_detail_screen.dart:1621`), the `onCommentTap: _openReplyToComment` wiring (`:1495`) and `_openReplyToComment` (`:1140`), plus the pass-throughs at `comment_thread.dart:157` and `post_detail_screen.dart:1642`, and `test/widgets/comment_thread_test.dart:123`, `:147`.
  - `FocusedThreadScreen`: every reply chain starts with the composer-only prefix from previous screens, then the current session's ancestor rows above the reply target. A reply to the anchor includes all those rows. A reply below it also includes the `CommentThread` chain, which already starts at the anchor.
  - Nested Read more: `_onContinueThread` passes the resolved prefix and current ancestor rows as `composerAncestors`, separate from the rows the nested screen renders. It records the provider's removal sequence at hand-off so the next screen applies only later removals. Replaying an older removal could hide a comment the server has since restored.
  - Deep-link focus (`post_detail_screen.dart:679`, `_onContinueThread(subtree, const [])`): passes no chain, so no "N earlier" shows. Accepted.
- **Control:** the parent's author row ends with "N earlier" (chevron-up). It isn't shown when there are no ancestors. Tapping it expands the earlier comments and goes to Split.
- **Rows:**
  - Each ancestor is one line on a thread rail: avatar, name, then the start of its text.
  - The name takes at most half the row. The text fills the rest and is cut off with an ellipsis.
  - No timestamp on collapsed rows.
  - Tapping a row expands it in place to full text with its timestamp and a "Show less" button.
- **Cap:** the 5 nearest ancestors show. Older ones collapse into a "Show N more" row that expands all of them.
- **Removed ancestors:** a tombstoned ancestor (`isTombstoned`) is a one-line row with `RemovalCopy.forComment` and no name. Key on `isTombstoned`, never on `author`: current servers send a placeholder author with handle `handle.invalid` (`lib/models/comment.dart:320-324`); only older servers leave it null. It can't be expanded or quoted. A tombstone can't be the parent, because `CommentCard` drops `onTap`.
- **Parent marker:** the parent's avatar has a coral ring when earlier comments are shown, so it's clear which comment the reply goes to.
- **Not shown:** the parent's own replies. The current screen renders `CommentThread` with `maxDepth: 6` (`reply_screen.dart:912-918`), which shows them. The redesign drops them.

## Quote in reply

- **What exists (refreshed):** the context preview is already selectable. `_buildContext` (`reply_screen.dart:862-873`) wraps it in `SeparatedSelectionArea` and `ContentOnlySelectionScope` (`lib/widgets/separated_selection_area.dart`, from `cabc8f3`; spec in `docs/PRD_SELECTABLE_TEXT.md`). It uses the platform's default menu (Copy, Select all); `SeparatedSelectionArea` takes no `contextMenuBuilder`.
- **New work:** comment and post body text in the context pane (the parent, expanded ancestors, the post body) stays in a separated selection region, which gains a custom `contextMenuBuilder` that appends Quote in reply to the platform's items (Copy, Select all, and whatever else `SelectableRegion` offers, such as Share or Look Up). Other surfaces that use `SeparatedSelectionArea` keep the default menu.
- **Focus:** the selection region must never take focus from the editor, or the keyboard closes: `SelectionArea` requests focus on long-press. Use `FocusNode(canRequestFocus: false)`, through a new opt-in parameter on `SeparatedSelectionArea` (today it hard-codes its node, `separated_selection_area.dart:82`). In Flutter 3.47.2 `SelectableRegion` uses its node only to request focus and to clear on focus loss; Copy and Select all work without focus. The reply screen keeps one region over the whole context pane, because a non-focusable region drops out of `_unfocusOtherRegions` and `_isOnOtherRegionHandle` (`:96-114`). The full-screen tap-to-unfocus `GestureDetector` (`reply_screen.dart:728-735`) goes in the same chunk; while it exists any tap in the region unfocuses the editor. This is the first chunk, proven on both required devices before anything depends on it.
  - Constraint found in the refresh: `SeparatedSelectionArea` owns a focusable `FocusNode` and clears its selection through focus: an outside tap unfocuses it (`TapRegion.onTapOutside`), and `SelectableRegion` clears on focus loss. A node that can't take focus removes that clearing path, so chunk 1 must clear the reply screen's selection another way (the Clearing rule below) without changing the other surfaces.
- **Clearing:** a selection clears after Quote, on the first tap in the editor or text change in it (not a caret-only change), on a tap anywhere outside the region (header, handle, bar, author rows), and on a change between Peek, Split and Read, ancestor expansion, or the pane hiding. The editor tap needs a hook on `FacetTextField` or a `Listener` around the editor pane, since the editor already has focus.
- **Chunk 1 acceptance (widget tests):** long-press, drag a handle, Copy and Select all leave the editor focused and the text input shown; a tap inside the region collapses the selection and leaves the editor focused; an editor tap or text change clears the selection; the other `SeparatedSelectionArea` surfaces behave as before. Then the device checks.
- **Not selectable:** names, timestamps, controls, collapsed rows and tombstone rows (`SelectionContainer.disabled`). `PostCard` limits selection to the title and body, as today (`post_card.dart:396-398`; `reply_screen_context_selection_test.dart:469-484` asserts Copy holds both), so the title can be quoted too. `PostCard` and `CommentCard` already wrap their metadata in `ContentOnlySelectionExclusion`; the new ancestor rows, tombstone rows, "N earlier" control and the parent's author row need the same.
- **Spoilers (decision 16):** spoiler text never enters quoted text, revealed or not: Quote in reply filters spoiler ranges out of the selection. Copy is unchanged from today. The prototype chunk picks the mechanism.
  - Refreshed: since `49c042d`, an unrevealed spoiler renders placeholder text (`x` for every non-whitespace character, `rich_text_renderer.dart:768-781`; inline runs `:1053-1060`, code blocks `_codeBlockSpans` `:831-860`), so concealed text can no longer leak. A selection across it still holds the `x` run, which Quote in reply would insert as text. A revealed spoiler is its real text and is selectable today.
  - Copy follows `PRD_SELECTABLE_TEXT.md` Behaviour 6 (`:46`, "Revealed spoilers copy as their real text"), as on every other surface.
- **Command:** one new atomic controller method, `insertQuote(String)`, with a single notification. It doesn't use `pasteUnformatted` plus `toggleBlock`, which removes a quote when the caret is in one and widens over code blocks.
- **Normalizing:** line separators are normalized, the ends are trimmed, and blank lines are dropped so one quote stays one block. Empty text does nothing.
- **Where it lands:** at the editor's selection, or at the end if the editor has never had a caret. A non-collapsed selection is deleted first, with `pasteUnformatted`'s join rule (the deletion joins lines with the upper line's blocks, `facet_editing_controller.dart:1835`), and the table then applies at the collapsed caret. The "In a quote" row is the one exception to landing at the caret.
- **Overlapping blocks:** a line can hold a quote and a heading, or sit in a code block inside a quote (the quote is always outer). The first matching row wins, in this order: code block, quote, heading, plain. Inside a quoted code block the enclosing quote stays, and the inserted code lines are inside it. "In a quote" joins the quote level of the caret's line. A quote inserted on a plain line directly below or above a quote of the same level merges with it, as the controller merges adjacent same-level quotes (`:1440-1455`). (Orchestrator choices from the 2026-12-04 review; not Bretton's decisions.)

| Caret | Result |
|---|---|
| Empty plain line | Quote lines, then an empty plain line with the caret |
| End of a plain line | Newline, quote lines, then an empty plain line with the caret |
| Mid-line or start of a non-empty line | The text before the caret stays above, the quote follows, then an empty plain line with the caret, then the text after the caret |
| In a heading | As above; text before the caret keeps the heading, text after it goes plain |
| In a quote | The lines join the caret's quote after its last line (the text at the caret isn't split), and the caret goes on an empty plain line below the quote |
| In a code block | The text goes in at the caret as code lines with no quote facet, and the caret stays at its end, inside the block |

- **Formatting:** the quoted text arrives without the source's formatting. Mentions and links in it go through live coloring and submit-time detection like any typed text, except inside a code block.
- **Facet budget:** Quote in reply is disabled when the insertion's cost exceeds `formattingBudget.remaining` (composer formatting PRD, 09-a). This needs a new controller query that dry-runs the insertion. Text and ranges apply in one step, or not at all.
- **After quoting:** the editor takes focus. From Peek or Split the screen stays there; from Read it restores the earlier state.

## Names

- **Rule:** author labels on this screen use `displayName`, falling back to `@handle` (the form the app shows today), at every spot: the parent row, ancestor rows, and the post author.
- **`PostCard`:** the reply context uses the display name, falling back to the handle. Split and Read show the community, author and time once in the header, without a second author footer. Other callers keep the standard handle.
- **Ellipsis:** long names and handles are cut off at the end. On narrow screens with large text, the timestamp and earlier count scale down to keep the author visible.
- **Screen readers:** the route's semantic label is "Reply to {name}" (`Semantics(namesRoute: true, scopesRoute: true)`), since the header has no visible name.

## Formatting bar

- **Layout:** Image button (`leading`, semantic label stays "Add image"), divider, then a horizontally scrolling row, then Hide keyboard (`trailing`):
  - Bold, Italic, Strikethrough, Spoiler, Code
  - a divider
  - Quote, Heading, Code block
- **Scroll fade:** each edge fades only while more buttons are available in that direction.
- **Button state:**
  - Active: a tinted tile (coral at 16% alpha) and a coral glyph. Color is never the only signal.
  - Disabled: `textMuted`.
  - Semantics labels and selected state as in the composer formatting PRD.
- **Spoiler** keeps Lucide `eye-off`. Its semantic label is "Spoiler".
- **Hide keyboard:** Lucide `chevron-down`, semantic label "Hide keyboard". It unfocuses the editor, which enters Read. Reply screen only.
- **Heading picker:** a horizontal strip above the bar, replacing the vertical `MenuAnchor` list. It holds H1, H2, H3, the loaded level when every touched line shares an H4–H6, a divider, then Normal.
  - Semantic labels stay "Heading N" and "Normal text".
  - The strip stays inside `TextFieldTapRegion` and takes no focus.
  - It closes on a pick, on focus loss, on tapping Heading again, and when the bar row or the editor scrolls (project rule: popovers close on scroll).
  - Tests that change with it: `test/widgets/composer/formatting_toolbar_heading_test.dart`, `facet_loaded_heading_test.dart`, `formatting_toolbar_budget_test.dart`, `test/screens/home/create_post_formatting_test.dart`, and `.maestro/e10_formatted_comment.yaml:108-112`.
  - `FormattingToolbar` owns it, so both screens get it. It counts against available height.
- **Visibility:** the bar shows only while the editor has focus. With Send in the header, there is no unfocused bar.
- **Image button (refreshed):** images landed in `bdbb244`, so the button is wired from the start: it calls the existing `_addImages` (`reply_screen.dart:607`: source picker, preparation, `ImageAttachmentsController`). The attachment strip (`ImageAttachmentStrip` plus `PreparingImagesTile`, today above the editor inside the scroll view at `:783-791`) moves to layout row 5. Image-only Reply enablement already exists (`_canSend`, `:372-375`). Edit mode has no image button, as today (an edit can't add images).
- **Tap targets:** the host controls (Image, Hide keyboard) get 48×48 targets, as `49511d3` gave Mention and Add image (`test/a11y/composer_a11y_test.dart`). The shared formatting buttons stay 44×44 and picker entries 44dp high (`formatting_toolbar.dart:248`, `:293-294`), as today; growing them would change create post too and is not in scope.
- **Create post:** gets the same bar styling (active tile, group divider, scroll fade, horizontal heading picker). No Image or Hide keyboard button is added. Its layout and Post button are out of scope.
- **Composer formatting PRD:** this section overrides `PRD_COMPOSER_FORMATTING.md:68` (the bar keeps `@`, image and Send) and `:73` (the picker).

## NSFW and sensitive context

The header switch labels the outgoing reply. It stays visible in Peek, Split, Read and edit mode, locks during submission, restores from `ComposerDraft.isNsfw` or the edited comment's self-label, and passes `isNsfw` to `onSubmit`.

The context pane independently conceals sensitive posts, comments and earlier rows until revealed. Reveal state follows the item across pane changes. Hidden content is unavailable for selection and quoting.

## Removed

Line numbers are `reply_screen.dart` at `9ee5499`.

- `_showComingSoonBanner` (`:568`), `_handleMentionTap` (`:598`), and the banner timer `_bannerDismissTimer` (`:121`, cancelled at `:347`). (`_handleImageTap` no longer exists: the image button calls `_addImages`, which stays.)
- The `@` button ("Mention user", `:1018-1033`) and `_ReplyToolbar` itself (`:927-1146`), including `onMentionTap`. Its image button becomes the new bar's pinned Image button; its inset and safe-area tracking moves to the screen.
- The bottom Send pill (`:1055-1101`).
- The scroll-to-bottom-on-keyboard logic: `_isKeyboardOpening`, `_onFocusChanged` (`:299`), the `jumpTo` (`:331`), and `_scrollController`.
- The keyboard-close detection at `:315-323`, which isn't gated on the app being resumed, and the rest of the screen's current `didChangeMetrics` body (`:307-343`) with `_lastKeyboardHeight`. `FacetTextField`'s gated version stays. The screen keeps a `didChangeMetrics` (and `_cachedView`) for the inset and safe-area tracking it takes over from `_ReplyToolbar` (Layout).
- The full-screen tap-to-unfocus `GestureDetector` (`:728-735`). Taps in the context pane must not close the keyboard.
- Tests that assert removed behaviour, by title:
  - `test/screens/compose/reply_screen_formatting_test.dart`: the focused bottom-bar test (asserts Mention user and Send in the bar) is updated; "unfocused: the formatting toolbar hides; @ shows its banner, image opens the source picker, and Send still submits" is rewritten as a Read-state test.
  - `test/a11y/composer_a11y_test.dart`: "Mention user is at least 48x48 and acts" goes; "guard: tapping outside the text field still dismisses the keyboard" (`:132-152`) inverts: a tap in the context pane leaves the editor focused.
  - `test/screens/compose/reply_screen_context_selection_test.dart` B2, B3 and B7 (around `:519-605`) assert the parent's nested replies and "Read 2 more replies", which the redesign drops; they are rewritten.
  - The edit title checks, `reply_screen_edit_test.dart:91-102` and `.maestro/e11_edit_comment.yaml:97`, stay as they are (decision 17).

## Edit mode

`943e20c` (on main) made `ReplyScreen` the comment editor (`editing: CommentView`, no `post` or `comment`, optional provider, no drafts, no image button). Entry points: `post_detail_screen.dart:1170`, `focused_thread_screen.dart:548`, and `profile_screen.dart:1287` (no provider).

- Header: Cancel and a Save pill, with the existing "Save comment" semantic label.
- No context pane, handle, Read state or draft strip. Hide keyboard unfocuses the editor and nothing else.
- The editor takes all the space. The formatting bar works as in a reply.
- The route label stays as `943e20c` set it. The header keeps the title "Edit comment" (`reply_screen.dart:756-758`) between Cancel and Save (decision 17).

## Unchanged

- **Submit and drafts:** the submit flow, draft save and restore (`CommentsProvider`), the auth-change pop, and the provider pin all behave as today. Existing regression tests for them keep passing.
- **Images:** picking, preparation, upload on send, sign-in-again on missing blob scope, and drafts owning their attachments (`_images.handOff()`) behave as today (`bdbb244`).
- **Draft strip:** it shows the same draft text the editor holds.
- **Pane state:** the pane size isn't saved with the draft. A reopened composer starts in Peek.

## Out of scope

- Display names on thread comment cards.
- Mention type-ahead.
- Fetching ancestors the opening screen doesn't have.
- Showing the parent's replies.
- Saving the pane size across composer sessions.
- Create post layout changes beyond the shared bar styling.

## Open questions

- Ancestor cap of 5 before "Show N more": confirm on device with a deep thread.

## Constraints

- **Physical-device check** (project rule for keyboard layout). Samsung with Gboard and an iPhone:
  - drag the handle while the keyboard animates
  - select text in the context pane while the editor has focus: the keyboard must stay open
  - Quote in reply with the caret mid-line and at the end
  - close the keyboard with Hide keyboard, and on Android with system back → Read, then resume from the strip
  - leave the app and come back: the screen must not enter Read
  - iPhone landscape with the keyboard up
  - the header NSFW switch is reachable and toggles in Peek, Split, Read and edit mode
  - TalkBack and VoiceOver: the handle exposes "Expand context" and "Collapse context" custom actions, and the clamped parent offers "Show full comment" without swallowing link and spoiler actions (a custom semantics action on the parent, or a separate button node beside the text, rather than a button wrapping the text)
- **Performance:** keyboard inset changes must not call `setState` above the panes or add a `MediaQuery` inset dependency inside them. The space rules track the inset every frame, so pane sizing happens in layout only (`CustomMultiChildLayout` or a custom render object over pre-built pane children), not in a `LayoutBuilder` that rebuilds them; a rebuild is allowed only when the hide threshold is crossed. The build-count test reads a `@visibleForTesting` counter on each pane. Both panes get a `RepaintBoundary`; the editor's is new. A widget test asserts that changing `viewInsets` across frames leaves pane build counts unchanged. State transitions may rebuild.
- **Tests:**
  - widget tests for Peek, Split and Read transitions, and each "Not Read" case
  - both reply targets (comment and post), including a sensitive post across states
  - ancestor rows, cap and expansion, and the chain from every entry point
  - the name fallback, and `PostCard`'s default staying `@handle`
  - constrained height: text scale 2.0, 320×568, landscape
  - menu quoting through the real context menu, and a long-press leaving the editor focused
  - spoilers absent from quoted text, concealed and revealed; Copy keeps revealed spoiler text
  - header pill states
  - the heading strip in both `FormattingToolbar` hosts
  - controller tests for `insertQuote`: every row of the caret table, multi-paragraph, non-collapsed selection, Unicode boundaries, and just-under, at and over the budget
  - existing selection tests keep passing or are updated for the new layout: `test/screens/compose/reply_screen_context_selection_test.dart` and the other `SeparatedSelectionArea` surfaces, which must not change
  - 48×48 targets for Add image and Hide keyboard in `test/a11y/composer_a11y_test.dart`; shared formatting buttons remain 44×44

## Refresh 2026-12-04

Rechecked against main `9ee5499`. What changed in the code since 2026-10-30, and what this PRD now says because of it:

- **Prerequisites landed:** decision 10 updated; Edit mode section points at `943e20c` instead of `tdd/comment-edit`.
- **Images landed (`bdbb244`):** the image button is wired from the start, not hidden; the attachment strip moves from above the editor to below it; image drafts stay as they are. `docs/PRD_IMAGES_MOBILE.md` is untracked in the main checkout and not on this branch.
- **Selection exists (`49c042d`, `cabc8f3`):** "no selection exists" was wrong. Quote in reply now extends `SeparatedSelectionArea` with a menu, and chunk 1 has a new constraint: that widget clears selection through focus, which a non-focusable node removes.
- **Spoilers:** concealed spoilers render placeholder text since `49c042d`; the leak the PRD described is gone, the placeholder and revealed-text cases remain.
- **Quote bars (`aa2f81c`):** the editor draws quote bars in its outer margin (`outerStartMargin: _composerPadding`); the editor pane must keep that 16dp start margin.
- **A11y (`49511d3`):** 48×48 targets for bar controls; tests to update listed under Removed.
- **Line references:** rechecked on 2026-12-04 and corrected after /second-opinion; most entries name the symbol too, since line numbers drift once chunk 1 lands (comment_thread, post_detail_screen, focused_thread_screen, post_card, reply_screen, `PRD_COMPOSER_FORMATTING.md:68`). `focused_thread_screen`'s ancestor rows are now records with a removal sequence and session stamp.
- **Pending at the time:** `feature/nsfw-autolabel`; the header switch is now covered under "NSFW and sensitive context".
- **Decisions:** none changed except the timing in decision 10. Four new open questions, answered 2026-12-05 as decisions 16–19.
- **/second-opinion, 2026-12-04** (code-reviewer, comment-analyzer, codex, agy): added the 5th space rule, comment images, Read's dismissal callback and zero-height semantics, image-upload failure in Read, chunk 1 acceptance and clearing, the caret-table precedence, layout-only sizing, a separate nested chain argument, the tombstone author note, the full test fallout lists, and the 44dp formatting-button scope note.

## Acceptance

- **Parent comment:** a 30-line parent can be read in full without closing the editor, and the editor keeps its caret and scroll position.
- **Earlier comments:** a reply four levels deep, opened from the thread, shows the earlier comments from the composer, and any of them can be quoted into the reply.
- **Read on iPhone:** the keyboard can be closed from the bar, and the draft resumes with its caret and scroll position.
- **Spoilers:** no spoiler text reaches a reply through Quote in reply; Copy follows the app-wide rule.
- **Header and bar:** no "coming soon" banner anywhere on the screen. Send lives in the header. The formatting bar shows every format, with the image button pinned left (reply mode).
- **Names:** a commenter with no display name shows their handle, and a long name or handle never pushes the timestamp or "N earlier" off the row.
- **Edit mode:** editing a comment shows the editor alone, with Save in the header.


## Implementation notes

Built by /prd-loop on `prd/prd_reply_composer_redesign` (base 9ee5499). Squash commits:

- 01 Selection in the context pane never takes focus from the editor — 5a7ca51
- 02 Quote in reply — 1b0194b
- 03 Reply pill in the header, new reply bar, no `@` — 61ca0ce
- 04 Formatting bar styling and the horizontal heading strip — fa011b8
- 05 Two panes with Peek and Split, comment parent — 728aded
- 06 Read state — 95b8652
- 07 Post context in Peek, and a post reveal that survives state changes — e052ba1
- 08 Earlier comments in the context pane, chain from the post thread — 51fb152
- 09 Ancestor chains from the focused thread screen — c80e968
- Merge of origin/main (c67f7d5) before chunk 10 — 1ed7274
- 10 NSFW switch reconciliation — e1bed47

### Layout and states

- `lib/screens/compose/reply/reply_layout.dart` holds `ReplyPaneController` and the layout delegate (rules 1–5, rule-5 fallback column). Shape changes rebuild only the layout in a post-frame callback; a GlobalKey keeps editor state across the column switch. `ReplyPaneBuildCounts` is `@visibleForTesting`.
- `pane_handle.dart` tracks drag velocity itself (the stock fling ignores 40px flicks).
- `ReplyPaneController.reading`/`enterRead()`/`leaveRead()`: Read keeps Peek/Split underneath, `showsFullContent` is true in Read, and `enterRead` cancels an in-progress handle drag. `expand()` in Read sets Split (full height) as the restore state without leaving Read. A drag ending in Peek resets the context scroll to 0.
- In Read the context pane runs to the draft strip (no handle, no attachments). The editor always sits under Offstage + ExcludeFocusTraversal (active in Read) and keeps its last non-Read size so its scroll survives.
- `draft_strip.dart` `DraftStrip`: key `replyDraftStrip`, preview `replyDraftStripPreview` (2 lines, 16/1.4); copy "Your reply", "Keep writing", "Write a reply", "N image(s)".
- Screen entry points: `_enterRead` (reply mode only), `_resumeWriting` (strip tap, Quote in reply from Read, failed image send from Read; each refocuses the editor), `_hideKeyboard`. Edit mode: Hide keyboard never enters Read.
- `FacetTextField` has optional `scrollController` + `expands`, key `replyEditorViewport` on its viewport, and `onKeyboardDismissed`. The Android `social.coves/ime` channel's `hiding` event and the zero-inset fallback both use `_dismissKeyboard`. The screen has no keyboard-close unfocus of its own.
- The screen owns `_keyboardInset`/`_safeAreaBottom` ValueNotifiers. `Padding` follows the platform inset directly, even after the formatting bar disappears. The safe-area band uses `surface` while the bar shows and `canvas` otherwise.
- Header: `replyNsfwToggle`, `replyPill`, semantics 'Send comment'/'Save comment', route label 'Reply to {name}' (no-author placeholder gives 'Reply').
- Bar: `FormattingToolbar(leading: [Add image, SizedBox(key 'replyBarImageDivider')], trailing: [hideKeyboard], editorScrollController: _editorScrollController)`. Hide keyboard is a GestureDetector + 12 padding around LucideGlyph chevronDown (48×48).
- `FormattingToolbar` is a StatefulWidget; any editor scroll offset change closes an open heading strip, except while a scroll opened during settling (`isScrollingNotifier` true) is still settling. The strip is in the toolbar's Column (adds 44dp while open), with text "H1".."H6" and "Normal text"; hosts unmount the toolbar on focus loss, which closes the strip. The left and right fades are keyed `formattingToolbarScrollFadeStart` and `formattingToolbarScrollFade`, respectively, and use constant `_rowWidth = 8 * _FormatButton.size + _groupDividerWidth` (update if shared buttons change).
- Geometry: at 320×568 with a 260 inset the Split pane height is 59 (the editor's 3-line minimum of 100 clamps the 60% split).

### Context pane

- `SeparatedSelectionArea({focusable = true})` is fixed at construction; public `SeparatedSelectionAreaState` exposes `clearSelection()` and `quotableText`; `extraMenuItemsBuilder` (null = default menu). The screen clears through `_contextSelectionKey.currentState?.clearSelection()`.
- A non-focusable region clears on `TapRegion.onTapOutside` (no unfocus), on any pointer down in another SeparatedSelectionArea, and when its route is covered (stays cleared after pop). Editor text changes clear it via `_lastText` in `_onTextChanged`; caret-only changes don't. All regions share TapRegion groupId `SelectableRegion`, so a second region's taps are not "outside" the first; the host must clear.
- Handle visibility comes from the painted handle rect (vertical containment within the Scrollable's viewport), re-checked post-frame while handles show; the scroll listener is keyed on the ScrollPosition. The context menu gets top padding equal to the viewport top. A handle just inside the pane's bottom edge can still draw partly below it.
- The context pane's SeparatedSelectionArea sits inside the pane's SingleChildScrollView (outside it breaks separated Copy/Quote newlines and spoiler exclusion).
- Quote: `UnquotableTextSpan` marks every spoiler run; `QuotableParagraph.wrap` drops marker runs by rendered offsets; Copy plainText is unchanged. Code-block `QuotableParagraph` sits outside the horizontal SingleChildScrollView (a Scrollable's selection container drops quotable text). 'Quote in reply' is on the context region only: `insertQuote` (returns bool; `canInsertQuote` false when normalized text is empty) → clear selection → refocus. A 4th context-menu item overflows into "More" at 400px test width.
- Reveal state: `RichTextRenderer` takes optional caller-owned `revealedSpoilers`; the screen owns `_revealedParentSpoilers` (comment and post) and `_parentPostRevealed` ValueNotifier<bool>. `PostCard` gained `revealed`/`onRevealChanged`, `showAuthorDisplayName`, `revealedSpoilers` (all default off).
- `post_context.dart` `PostContext`: Peek has no PostCard; Split/Read show the full PostCard. All three states use `DetailedPostView.titleStyle` (15/1.35/w600) and `bodyStyle` (13.5/1.5/w400). The handle shows when clamped, concealed, or with a non-Unknown embed. Clamped post semantics action 'Show full post'.
- `peek_parts.dart`: `ReplyAuthorRow` (key `replyParentAuthorRow`, `ringed` → `replyParentAvatarRing`, `trailing`), `PeekText`, `PeekLeavesOutState`, `replyAuthorName`, `imageCountLabel`, `ReplyTimeAgo`, `ReplyCommentBody`, `commentImageLayout`, `replyContextNameStyle`/`replyContextAvatarSize`.
- Comment images (decided): count label in Peek, images as in `CommentCard` in Split and Read, handle shown whenever there are images.

### Earlier comments and chains

- `ReplyScreen.ancestors` is `List<ThreadViewComment>`, root first, default empty. `CommentThread.onCommentTap` is `void Function(ThreadViewComment, List<ThreadViewComment> ancestors)?` (passes `ancestors`, not `childAncestors`).
- `ancestor_rows.dart`: screen-owned `EarlierComments` ChangeNotifier (shown, show-all, expanded rows, per-ancestor revealed-spoiler sets), `EarlierToggle`, `AncestorRows` (cap 5). The screen clears the context selection on any `EarlierComments` change. `CommentContext` is a StatefulWidget taking `earlier:`; Peek never renders rows.
- Expanded ancestor rows show their images, as in the thread (decided). Collapsed rows of comments with text+images show text only.
- `_FocusedThreadBodyState._screenRows` prefers the provider's loaded copy. Otherwise it applies removals since each snapshot's `removalsSeen` (initially 0, updated on refresh). A provider change sets that watermark to null: the row can still render with removals applied since 0, but does not enter a reply chain until loaded or refreshed for the new session.
- `_composerRows` resolves the unrendered `composerAncestors` prefix from the loaded tree first. For missing rows it uses same-session snapshots only, applying removals since `composerRemovalsSeen` (default 0). Each `_onContinueThread` passes the resolved prefix plus current screen rows and sets `composerRemovalsSeen` to `provider.removalSequence` for the next screen.
- The post thread renders comments to depth 6, so it reaches at most "6 earlier"; deeper chains come through FocusedThreadScreen ("15 earlier" at depth 16). In Split with the keyboard up, "Show 1 more" needs a short scroll (PRD anchoring rule).

### Tests and Maestro flows

- Harness `test/test_helpers/reply_screen_harness.dart`: `pushReply(post:, comment:)`, `pushEdit(tester, comment:)`, `notifyAuthListeners()`, `sendButton`/`tapSendAndPumpUntilInFlight` find 'Reply'. `testReply` takes an optional platform (default Android). Formatting helpers `openReplyOnPhone`/`setKeyboardInset`.
- `reply_context_text_helpers.dart` (incl. `captureClipboard`) and `reply_panes_test_helpers.dart` (incl. `hideReplyKeyboard`); preview builders `previewPost(title, facets, displayName)`, `previewLinkEmbed`, `previewTappablePost`, `previewSpoilerPost`.
- Maestro: e13 selects text in Peek and hides the keyboard; e14 Quote; e15 Peek/Split; e16 Read; e17 post reveal; e18 earlier comments; e19 focused-thread chains; e20 NSFW header switch. e13/e14 target a 'QA c2 comment' by text, so they can run before or after e11_reply_image.
- e4 uses Cancel to save the draft. In e8, Back with the keyboard open enters Read; a second Back closes the composer. If the first Back already closed it, e8 skips the second press.

### Open deferred findings

- 06: no test pins `leaveRead`'s selection clear (a context selection made during a gated upload from Read would survive into Split on upload failure if it were removed).
- 07: no test for the media label on a concealed no-text post.
- 08: no test for re-aligning the parent when returning from Peek with rows expanded. Collapsed rows of comments with text+images show text only (PRD-conformant, unasserted).
- 09: no test pins that the nested Read more hand-off uses the loaded-tree copy rather than the opening screen's retained snapshot (stale pre-edit text in a narrow refresh race; the mutation `_ancestors.map((a) => a.row)` survives).

### Physical checks still owed

Samsung with Gboard + iPhone unless noted; any iOS fix lands before main.

- 01 and 04: iPhone only.
- 02: Quote mid-line and at line end, keeping the keyboard and IME composing.
- 03: the bar rides the keyboard; header Reply/Save submits; Hide keyboard.
- 05: handle drag during the keyboard animation; context selection with the keyboard up and no handle over Cancel; iPhone landscape; TalkBack/VoiceOver pane actions.
- 06: Hide keyboard and system back enter Read; resume from the strip; leave and return to the app; 30-line parent on iPhone.
- 08: TalkBack/VoiceOver read the ancestor rows, "N earlier", "Show N more"; the cap's feel with the keyboard up.
- 10: the header NSFW switch is reachable and toggles in Peek, Split, Read and edit mode, keyboard up and down.

Maestro flows e16–e20 were added. e11_reply_image still fails at its known post-submit scroll. The c5 header comment lists an outdated deep-chain post URI (current: at://did:plc:vfwril2cjdbj2i3smrb3duke/social.coves.community.postv2/3my53kwbw5k6s).

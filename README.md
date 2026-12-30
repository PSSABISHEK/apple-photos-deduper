# Photo Review for Mac

Find similar still photos taken within **60 seconds** of one another in the
System Photo Library. Compare two shots side by side and decide what to delete.
Nothing is selected automatically. This is not a library-wide exact-copy finder.

## Download and install

The [v1.4.1 release](https://github.com/PSSABISHEK/apple-photos-deduper/releases/tag/v1.4.1)
is for **Apple silicon Macs (arm64) running macOS 14 Sonoma or later**.
The app is ad hoc signed, **not Developer ID signed or notarized**. Gatekeeper
may block the download. If it does, leave macOS security settings in place and
[build from trusted source](#build-from-source) instead.

1. Download `PhotoReview-v1.4.1-macOS-arm64.zip` and its `.sha256` file from
   the release assets. Keep them in the same folder.
2. In Terminal, from that folder, run
   `shasum -a 256 -c PhotoReview-v1.4.1-macOS-arm64.zip.sha256`.
   If the result is not `OK`, do not open the ZIP.
3. Double-click the ZIP in Finder, move **Photo Review** to Applications and
   open it. Turn on **Offline only** before scanning to exclude photos that
   need a download for analysis or review.

**Before deleting:** Review each selection and keep a backup. Deletions are
from Photos, not just this Mac. With iCloud Photos they sync across devices
and affect Shared Library participants, even if you scanned offline.

## Build from source

Requires macOS 14 or later and a Swift 6 toolchain (recent Apple Command Line
Tools or Xcode). There are no third-party dependencies. To build this release:

```sh
git clone --branch v1.4.1 --depth 1 https://github.com/PSSABISHEK/apple-photos-deduper.git
cd apple-photos-deduper
./Scripts/package.sh
open "dist/Photo Review.app"
```

The script builds a release executable for this Mac's architecture, assembles
and ad hoc signs the app, verifies the signature, and creates `dist/Photo Review.zip`.
Use the app bundle rather than `swift run` for the Photos permission description.
No paid developer account is needed for local use.

## Photos access and privacy

1. Set **Offline only** before choosing **Scan local photos**. This Mac remembers
   the switch. Allow Photos read/write access when macOS asks.
   PhotoKit needs this access to read existing photos and submit deletions you
   confirm. **No app login, Sign in with Apple, or iCloud credentials are needed.**
   If denied, check System Settings > Privacy & Security > Photos. Limited access
   only scans the items macOS makes available. For an unavailable library, open
   the System Photo Library in Photos and check its drive.
2. The app checks dates first, skips isolated shots and requests current rendered
   images one at a time. It excludes hidden items, videos, Live Photos and animated
   images. Individual burst frames can be compared where available but are
   read-only to avoid removing a stack. Undated stills, missing iCloud images
   and failed reads/analyses are counted separately. **Cancel** stops a scan.
3. Analysis runs on this Mac. Photos, feature prints and scores are not uploaded
   or saved by this app. No direct Photos database access or face identification
   is used. Photos manages caching and sync independently of this app.

### Choosing a download policy

- **Offline only on:** Before comparing a candidate, the app checks that Photos
  can provide both the 640-pixel analysis image and the 1600-pixel review preview
  locally. It doesn't require the full original. The extra check can make scans
  slower. Candidates that need iCloud are counted separately from failed reads.
  There are no download prompts or network-enabled image requests. Enlarging
  reuses the preview. If Photos evicts a preview later, the card shows a notice
  instead of offering a download. You can deselect, skip and revisit the group.
- **Offline only off (default):** Scans and previews still start locally.
  **Retry with iCloud** allows downloads only for previously unavailable
  candidates, then rebuilds the groups and resets review. A larger preview
  may need its own explicit download.

Choose **Finish review** to change the switch for the next scan. In either mode,
size checks never download originals. Offline only does **not** turn off iCloud
Photos sync or make a confirmed deletion local to this Mac.

## Review and removal

Groups appear **newest first**, based on the latest shot in each group.
Within a group, shot #1 is the newest. Ties use a stable photo identifier.
The same numbers and order carry through to the deletion review.

1. Click a preview to enlarge it. In larger groups, use the numbered buttons to
   change the right-hand shot and **Swap sides** to change the reference. Hearts
   mark favorites. Select each shot you want to delete, including **both #1 and
   #2** if desired. Click its button again to deselect it.
2. **Next** keeps your pending choices and advances without deleting anything.
   Use **Back** at bottom left, even at the end, to revisit earlier groups with
   their comparison and selections intact. **Keep all** clears just this group's
   choices and advances. **Skip** defers an unselected group until the end.
3. Choose **Review deletion** at any time to review all pending shots by group,
   number, time, favorite status and original file size. If every shot in a group
   is selected, you must check its warning: **no keeper will remain**.
   Cancel to edit choices. Each new review starts with all warnings unchecked.
4. Confirm to send one combined deletion request for this batch. **macOS does
   not provide an Always Allow setting for this Photos prompt.** The system may
   still ask you to approve the request. Choosing Don't Allow does not submit
   another request automatically. Pending choices stay in memory after cancellation.

The app rechecks access, group membership, eligibility and asset metadata before
submitting the exact selection. A stale group stops the whole batch for a rescan.
Only after Photos reports success and the app re-fetches the affected groups
to verify the result does it count removals and retire those groups from Back.
Finishing or restarting review discards pending choices, not confirmed changes.

### Resume a review

**Keep all** and **Next** with no selection mark the current group as reviewed.
**Back** reopens it. Skipped groups, unfinished groups and unconfirmed deletion
choices are not marked complete. After a verified deletion, any remaining group
of two or more survivors is remembered as reviewed.

Each scan still analyzes nearby photos and forms fresh groups before omitting
unchanged completed groups. This saves review time, not scan time. New members,
changed capture or modification dates and other metadata changes bring groups
back for review. Choose **Finish review**, then **Reset review progress** on
the start screen to include previously reviewed groups in the next scan.

Only a one-way digest per completed group, based on its membership and photo
metadata, is saved in this Mac's app preferences. There is no saved image,
face template, similarity index, score, pending selection or deletion approval.

### What the size means

**Review deletion** checks only selected shots. It counts bytes in each primary
original still file, one at a time, without saving the file or downloading it
from iCloud. This may take a moment for large batches. Cancel to stop and keep
your choices. Previews, edited copies, alternate formats and adjustment data
are not counted. If the original is unavailable locally or cannot be measured
reliably, its size is **unknown**, not zero. Partial totals show the measured
amount and how many photos have unknown sizes.

After each verified deletion, **Deleted photo data** shows the last batch and
the running count and size for this scan, including at the end of review.
Cancelled, failed and unverified batches do not add to the totals. A new scan
starts new totals. These are original file sizes, **not measured free space**.

**Deletion is from Photos, not just local storage.** If iCloud Photos is already
enabled, deletions sync to other devices and affect Shared Library participants.
Recovery in Recently Deleted is normally available for up to 30 days; the app
never empties it. Changes to storage usage depend on sync and retention, so
there is no guarantee of immediate savings or a specific number of bytes.

## Reading the score

**0–100 is a relative recommendation to delete, not a probability. Higher means
more evidence for deletion.** A low score does not certify a good photo.

- Groups are built chronologically before review sorting and never overlap.
  Every pair must be within the group's
  60-second span and match by Vision revision 2 feature-print distance (at most
  0.60). A chain of individually similar neighbors is insufficient. The cutoff
  was calibrated on synthetic shifted, blurred and unrelated scenes, not on
  a representative personal library.
- For prominent people, Vision also compares the **foreground**. Every pair
  must have the same number of detected subjects, with each inset body region
  matching left to right (distance at most 0.56). This can reject similar
  scenery with different clothing or poses even when faces are small. It does
  not identify anyone. Missed detections or similar outfits can still produce
  false matches; large changes of pose or framing can split related shots.
- Sharpness uses center-weighted luminance detail at a common scale, prioritizing
  a comparable face or person region across the group. It falls back to the
  whole image if regions are missing or inconsistent. Blur and missed focus
  count once. Texture, noise and intentional soft focus can mislead it.
- When every shot has one sufficiently large, confident face in a comparable
  position, Vision face capture quality contributes 30% and sharpness 70%.
  This combined signal can reflect pose, expression and focus; it cannot diagnose
  a specific problem or judge a whole-body pose. Otherwise only sharpness counts.
- The gap from the best combined quality is discounted for less certain matches.
  Shots within 7 score points of the best are treated as near ties. A keeper
  is suggested only if one shot clearly leads. Always compare the images yourself.

## Verification

```sh
./Scripts/test.sh
codesign --verify --deep --strict --verbose=2 "dist/Photo Review.app"
```

The test script runs `swift test`, adding the installed Swift Testing framework
and runtime paths on standalone Command Line Tools. Automated tests use generated
images, simulated PhotoKit callbacks and a fake library, never your Photos.
They cover foreground grouping, subject focus, local progress and reset,
cancellation, missing local previews, opt-in downloads, newest-first review, stale
selections and keepers, review history, multi-group requests, no-keeper consent,
failed writes, selected-only size checks, unknown sizes and post-write verification.

**Manual checklist (disposable library only):** Use a separate macOS test
account with a disposable System Photo Library, not a personal or shared library.

1. Import disposable stills with matching and unrelated scenes, rotated shots,
   favorites, a burst, and a pair more than a minute apart. Check permission
   denial, grant, revocation, scan cancellation, grouping, orientation and zoom.
2. Check that selections start empty. Select both shots in a pair and one shot
   in another group. Go Back from the end; verify choices and comparison sides.
   Check the pending count, the no-keeper warning, and that cancelling and
   reopening review resets approval without discarding choices. Compare the
   displayed sizes to the original test files, not to the rendered previews.
3. Edit or remove a keeper in Photos before confirming. Expect a rescan request.
   With fresh disposable shots, decline the system prompt, then confirm a new
   batch. Check only the listed shots are in Recently Deleted, that Back cannot
   revisit committed groups, and that the scan total includes only verified
   batches. Restore the test photos.
4. Only with an isolated test iCloud account, check optimized-storage downloads,
   cross-device sync and recovery. Real system prompts, library mutations and
   iCloud behavior are not verified by the automated suite. Turn on **Offline
   only**, relaunch and check that it stays on. Confirm that cloud-dependent
   previews are skipped without offering downloads. Turn it off and check
   that downloads require an explicit choice.
5. Keep one group, skip another and finish with discarded selections. Relaunch
   and rescan: only the kept group should be omitted. Edit one of its photos or
   add a matching neighbor and scan again. Check that resetting progress lets
   you revisit unchanged groups and never restores old selections.

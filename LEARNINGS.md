# Learnings

## What Has Worked

## Patterns and Preferences

## What Has Failed

## Task Notes

**2026-09-26 — Empty pose accessibility groups**
- Observation: Grouping pose markers with accessibilityHidden on an empty group left its identified element discoverable after Stop; the complete UI clear regression failed even though source review passed.
- Action: Conditionally construct each mode's pose group only when tracked right-arm joints exist. Retain the real Stop/Pause UI-tree absence assertions when changing overlay accessibility.
- Confidence: high

**2026-09-26 — Replacement during an unsettled seek**
- Observation: Replacement called Pause before retiring seek identity, so cancellation or failure preserved the clip but left Seeking displayed indefinitely. A held-completion matrix reproduced this despite the prior full suite passing.
- Action: Retire the old seek identity before settling replacement into Paused, while retaining its unconfirmed target so Play still requires a fresh successful seek. Keep cross-control failure cases alongside per-control tests.
- Confidence: high

**2026-09-26 — Camera backend initialization ownership**
- Observation: The preview getter and queued Stop could both first-access the lazy capture session. Immutable production backend construction before manager publication removes that allocation race; injected managers can still omit camera resources.
- Action: Preserve the single initialized backend for preview, configuration and teardown. Do not reintroduce independently lazy session/output resources when extending capture injection.
- Confidence: high

**2026-09-26 — Simulator result finalization**
- Observation: Xcode printed all 145 passing tests but stalled in XCTHRunDestinationAllocator.collectSimulatorDiagnostics, leaving the bundle incomplete. The unchanged full suite finalized successfully with `-collect-test-diagnostics never`.
- Action: Require successful xcodebuild exit and a finalized result summary, not just passing test log lines. If this host repeats the diagnostic-collection stall, retain the incomplete attempt and rerun the complete selector set with that supported flag.
- Confidence: high

**2026-09-26 — Imported media consumer lifetimes**
- Observation: The retirement regression deleted an imported file during shutdown while a seek completion still retained its AV consumer. Cancelling metadata work similarly does not prove that the suspended asset reader has finished.
- Action: Retain the explicit media handle through metadata, readiness, seek, event, time and executing frame-reader callbacks; release session ownership only after original-owner AV teardown. Keep provider copying synchronous and distinguish pre-selection dismissal from dismissal while a selected provider is pending.
- Confidence: high

**2026-09-26 — Playback effect fixture teardown**
- Observation: VideoPlayerManager calls injected pause/loop removal during deinit. The new PlayerEffects fixture crashed after its first test when those callbacks captured an already-deallocated fixture with unowned self; weak captures preserved teardown and the complete suite passed.
- Action: Keep playback effect teardown captures weak, and retain old tick/event closures in a manager-deallocation test to verify they neither retain nor revive the manager.
- Confidence: high

**2026-09-26 — Camera startup and notification reconciliation**
- Observation: A failed physical start left captureRequested true and blocked every later Start. A successful start can also become obsolete before its state publication; the injected tests reproduce Stop during configure/start and backend changes before delivery.
- Action: Retire failed intent into a visible Retry state, inspect current backend state after dispatch, and physically stop a start whose operation was retired while AVFoundation was running. Keep one automatic recovery budget per explicit Start and reopen analysis only after the callback queue drain.
- Confidence: high

**2026-09-26 — Camera permission callback ownership**
- Observation: A held permission callback can report grant after the current authorization snapshot is denied, and one outstanding OS request can span Stop followed by a new explicit Start. The camera tests distinguish request identity from current capture intent and query authorization after state delivery.
- Action: Keep request coalescing separate from capture operation identity; let only current OS authorization and an active explicit Start reopen capture. A permission-only request or Settings grant must leave the camera stopped.
- Confidence: high

**2026-09-26 — Lifecycle regression simulator recovery**
- Observation: The full Phase 2 unit run passed its lifecycle tests but Xcode could not launch its second parallel simulator clone. Re-running the same complete unit target with `-parallel-testing-enabled NO` passed all 82 tests, including the Swift Testing scaffold.
- Action: If a future full run fails at parallel clone launch, retain that infrastructure evidence and rerun the complete target serially; require all class counts and zero skips before accepting the result.
- Confidence: medium

**2026-09-26 — Phase 2 playback plan review**
- Observation: Item/load identity alone in the draft end-event guard could not distinguish a queued notification from a previous playback timeline after seeking or replaying the same item. The independent checker caught this before implementation.
- Action: Bind end/error events to their originating playback run or reconcile fresh backend state after dispatch. Hold same-item notifications across a successful newer seek/Replay and verify the current run continues while valid current events still work.
- Confidence: high

**2026-09-26 — Phase 2 lifecycle planning**
- Observation: Phase 2 lifecycle regressions reproduced stale work across the camera check/admission and queued-callback boundaries. The completed tests also verify that delayed old-mode clears cannot erase the new mode's pose; source separation and directly observed ball presentation preserve immediate clearing.
- Action: Retain separate mode-owned pose presenters, expected-generation admission under the scheduler lock, and the stop/detach/drain restart fence. Keep acquired-buffer and already-queued callback regressions distinct.
- Confidence: high

**2026-09-26 — Phase 1 human acceptance**
- Observation: The user separately passed the evidence-limit review, original-five-frame association contract, and exact source/session/frame pose with the strict fallback above 0.70. These decisions resolve Phase 1's previously undefined edge obligations without adding runtime measurements.
- Action: Use `01-UAT.md` as the human acceptance record and preserve the Phase 4 clip/device/process-memory/audio obligations when describing Phase 1 as complete.
- Confidence: high

**2026-09-26 — Phase 1 UAT coverage precheck**
- Observation: The verify-work API gate parsed `01-COVERAGE.md`, which contains requirements coverage, as an API matrix and rejected it as empty. The phase only changes the existing on-device pipeline.
- Action: Keep the supported `No external API integration: <reason>` declaration in this phase's coverage document; preserve the requirements tables and enabled gate rather than inventing API rows.
- Confidence: high

**2026-09-25 — Phase 1 verification handoff**
- Observation: GSD rejected this roadmap's Phase 1 MVP goal until the existing goal was expressed as an "As a / I want to / so that" user story. After that correction, all deterministic checks passed, but the planned claims review and two unclassified edge items still required human resolution.
- Action: Validate MVP goal syntax before future phase execution, and preserve explicit human-review items in UAT even when implementation tests pass; do not mark an undefined edge probe as verified.
- Confidence: high

**2026-09-25 — Preparation buffer lifetimes**
- Observation: Two concurrent GridTrackNet preparations reached 16 distinct buffers as expected, but Core Image autoreleases kept two oriented intermediates alive into prediction (14 instead of 12). A scoped preparation autorelease pool released them before prediction without changing pixels or the eight-buffer cap.
- Action: Keep preparation and prediction temporary owners in scoped autorelease pools; verify weak buffer identities and raw-buffer destruction while worker and publication stages are held, rather than counting array entries alone.
- Confidence: high

**2026-09-25 — Bundled GridTrackNet output representation**
- Observation: The packaged model runs on the iOS 26.5 simulator and returns all three FP16 heads as `[1, 5, 48, 27]` with strides `[7680, 1536, 32, 1]`; the older reference omitted the singleton batch and spatial padding.
- Action: Accept only the explicit semantic five-frame/48×27 layouts and validate each head inside scoped byte access. Keep the bundled smoke separate from independently padded synthetic fixtures and from clip-accuracy claims.
- Confidence: high

**2026-09-25 — Rational cue boundary fixtures**
- Observation: Constructing the intended 4.1-second test timestamp with `CMTime(seconds:preferredTimescale:)` produced a value below the intended exact cooldown boundary; a seconds-based fixture obscured the distinction between a real rejection and rounding in test setup.
- Action: Build exact cooldown, equality, and horizon fixtures with integer `CMTime(value:timescale:)` values. Assert consumed/evaluated counts separately from cue counts.
- Confidence: high

**2026-09-25 — Owned prediction windows**
- Observation: The `.up`/768×432 preparation path retained the capture buffer directly; mutating its source changed the retained sentinel from 42 to 99. Allocating through the existing unit-scale resize path preserved the original pixels.
- Action: Keep preparation allocation unconditional for retained model frames and pass the same five-record snapshot through prediction and decoding; never re-read ring metadata after prediction.
- Confidence: high

**2026-09-25 — Bounded analysis publication**
- Observation: A track callback can synchronously reset its own `BallDetectionManager`; checking generation only when entering publication still allowed the pending apex callback to fire. The regression reproduces this without sleeps or model execution.
- Action: Recheck generation after observable pose/ball updates and track callbacks; hold the lease through the entire effect batch. Coalesce idle resets into one clearing publication and defer model clearing to its worker.
- Confidence: high

**2026-09-25 — Media ingress tracer**
- Observation: Adding a Swift overload to the display-link callback made its `#selector` reference ambiguous under Xcode 27; an explicitly named `processDisplayLinkFrame` callback compiles while the testable output-reader adapter retains `processCurrentFrame`.
- Action: Keep the Objective-C display-link selector unambiguous when extending the playback adapter; verify real capture PTS and copied display time through injected manager tests.
- Confidence: high

**2026-09-18 — Xcode Cloud manifest**
- Observation: `Tennis Trainer.xcodeproj/xcshareddata/xcodecloud/manifest.json` records project and target IDs, but does not define workflow triggers or TestFlight distribution.
- Action: Use the manifest for target association; continue checking Xcode Cloud workflow settings separately when verifying releases.
- Confidence: high

**2026-06-29 — Live camera stop responsiveness**
- Observation: `CameraManager` previously used the same serial queue for `AVCaptureVideoDataOutput` frame callbacks and `AVCaptureSession` start/stop calls, so stop requests could wait behind expensive Vision/Core ML frame processing.
- Action: Keep capture-session lifecycle work on a dedicated session queue, send frame analysis to a separate video-processing queue, and gate frame callbacks immediately when stop is requested.
- Confidence: high

**2026-06-29 — Xcode Cloud release trigger**
- Observation: The local release branch is `main` tracking `origin/main`, but Xcode Cloud workflow triggers and TestFlight distribution settings are not stored in this repo.
- Action: When asked to update TestFlight from this repo, commit only the intended files and push `main` without staging unrelated local worktree changes, then confirm the Xcode Cloud workflow has a `main` trigger, archive action, TestFlight distribution, and build-number handling.
- Confidence: medium

**2026-06-29 — Build numbering for cloud releases**
- Observation: This repo does not currently include `ci_scripts`, and `CURRENT_PROJECT_VERSION` is set to `1` in the Xcode project, so repo-side build-number bumping is not configured.
- Action: If Xcode Cloud uploads fail or no new TestFlight build appears, check whether the workflow manages build numbers server-side or add a `ci_post_clone.sh`/project setting flow to set a unique build number before archive.
- Confidence: medium

**2026-06-29 — App Store icon validation**
- Observation: The app is portrait-only, and setting the app target to `TARGETED_DEVICE_FAMILY = 1` makes Release asset compilation use `--target-device iphone` while the compiled product can still include the required `AppIcon60x60@2x.png` and `AppIcon76x76@2x~ipad.png` compatibility icon files.
- Action: For TestFlight validation fixes, keep `INFOPLIST_KEY_CFBundleIconName = AppIcon`, keep concrete PNG-backed `AppIcon.appiconset` entries, and verify the built Info.plist has `UIDeviceFamily = [1]` plus `CFBundleIconName = AppIcon`.
- Confidence: high

**2026-09-18 — GSD installation**
- Observation: GSD Core 1.14.0 was installed globally for Codex in `~/.codex`; this repository does not need a local GSD installation. The desktop shell did not expose `npx`, but the existing mise Node installation at `~/.local/share/mise/installs/node/24.16.0/bin` supplied it.
- Action: Use the global GSD skills for this project; when running npm tools from the desktop shell, include the installed mise Node bin directory in PATH.
- Confidence: high

**2026-09-19 — Codebase mapping**
- Observation: `BallDetectionManager` checks and resets `isInFlight` inside closures submitted to its serial inference queue, so the flag does not reject queued requests. `GridTrackNetDetector` also reads timestamps and frame mappings separately from the synchronized prediction, permitting input metadata to drift between those operations.
- Action: When planning inference reliability work, verify queue admission and capture frames, timestamps, and mappings together; do not assume the PRD's stated single-flight drop policy is implemented by this flag.
- Confidence: high

**2026-09-24 — GSD project initialization**
- Observation: The approved first milestone is reliability of the existing toss-apex cue in both live-camera and saved-video modes, including synchronization, stale-feedback prevention, overlay alignment, permission recovery, playback lifecycle, and clip/device validation.
- Action: Use `.planning/PROJECT.md` as the milestone scope; keep trophy/contact cues and other strokes deferred while retaining portrait, right-handed solo practice.
- Confidence: high

**2026-09-24 — GSD workflow preferences**
- Observation: This project uses automatic execution within approved scope, coarse phases, parallel work, Git-tracked planning docs, inherited agent models, full instructions, research, plan checks, verification, and source-drift checks. Extra PR sections are disabled.
- Action: Preserve these choices in `.planning/config.json` when resuming initialization or running phase workflows; do not re-prompt for preferences already approved.
- Confidence: high

**2026-09-25 — Reliability roadmap**
- Observation: The user approved all 17 reliability requirements and the four-phase roadmap organized around complete user outcomes. Clip/device evidence is not yet available, and the accepted requirements call for criteria fixed before final scoring.
- Action: Keep requirement ownership explicit in `.planning/ROADMAP.md`; begin validation protocol and baseline collection with the first implementation phase, then consolidate final evidence after the fixes instead of postponing all tests and fixture acquisition until the last phase.
- Confidence: high

**2026-09-25 — Phase 1 test planning**
- Observation: `AppRuntime.isRunningTests` suppresses camera/audio setup, but direct `BallDetectionManager` construction eagerly creates the Core ML detector, and `VideoPlayerManager.setupBallDetection` does not suppress that construction.
- Action: Inject fake inference and pose dependencies before production services are constructed when adding deterministic pipeline tests; do not assume the existing test guard makes every manager safe to instantiate.
- Confidence: high

**2026-09-25 — Local simulator preflight**
- Observation: This host currently has Xcode 27.0 and an available iPhone 17 Pro simulator on iOS 26.5; the repository's example iPhone 15 destination is absent. Reading CoreSimulator state succeeded after sandbox escalation.
- Action: Use the discovered iPhone 17 Pro/iOS 26.5 destination for Phase 1 test commands, recheck availability in future sessions, and distinguish sandbox service-access errors from app test failures. Keep the app's iOS 18.5 deployment target.
- Confidence: high

**2026-09-25 — Pose fallback plan review**
- Observation: The initial Phase 1 plan conflated invalid frame/window metadata, which rejects analysis, with mismatched per-sample pose, which must become missing and use the existing height fallback under CUE-04.
- Action: Keep these failure cases separate in implementation and tests. For mismatched pose, test a cue above 0.70 and suppression at/below 0.70 with valid frame metadata, cooldown satisfied, and all other eligibility conditions met.
- Confidence: high

**2026-11-21 — Backhand prototype scope and calibration**
- Observation: The user subsequently authorized a functional C3 first version with minimal infrastructure. The implementation uses two reference poses, separate live/clip calibration, and pose-only analysis within the existing admission/generation guard; paused-frame calibration reads an oriented image outside the cue timeline.
- Action: Iterate from on-court use before expanding to other cues or formal evaluation infrastructure. Keep the checkpoint a projected movement marker, preserve the serve roadmap, and retain the imported-file lease and timeline checks around asynchronous calibration reads.
- Confidence: high

**2026-11-21 — Simulator body-pose model availability**
- Observation: On this host, the iOS 26.5 simulator's real paused-frame Vision request failed with `Missing weights path cnn_human_pose.espresso.weights`. Image extraction worked; the same integration check passed with injected pose extraction, and the detector/pipeline and UI-control tests passed.
- Action: Keep simulator frame/timeline checks independent of Vision model availability. Verify actual arm tracking and event-to-ear timing on an iPhone; do not count synthetic observations or the UI smoke test as camera accuracy evidence.
- Confidence: high

**2026-11-23 — Verified TestFlight workflow configuration**
- Observation: App Store Connect's enabled `Default` workflow watches all file changes on `main`, archives the `Tennis Trainer` scheme for App Store Connect, and distributes to the internal `Testers` group. GitHub recorded the prototype push, but Xcode Cloud produced no build status. Its GitHub installation retained repository access. After re-saving the workflow, adding a manual `main` fallback, and pushing a real documentation change, build 9 started with `Code push` and successfully archived/uploaded. The next push, `c8358a0`, did not start a build during the observation window; build 10 was started manually from the `main` build group's menu. The missed triggers' cause remains unconfirmed.
- Action: Check the cloud build for the exact pushed commit before reporting TestFlight delivery. If no build starts, inspect both start conditions and repository lookup; an enabled workflow and installed GitHub app alone do not establish that the trigger is working. Use the branch build group's `Start Build` fallback when the top-level manual picker is empty, and verify the internal group's build status separately from archive success.
- Confidence: high

**2026-11-23 — Automated TestFlight encryption metadata**
- Observation: Cloud build 9 uploaded successfully but remained at `Missing Compliance`, blocking its TestFlight post-action. The app target uses Apple frameworks, has no third-party package/framework dependencies or app-provided encryption, and omitted `ITSAppUsesNonExemptEncryption` from its generated Info.plist. Build 10 with the declaration uploaded without that blocker. Its cloud distribution post-action remained queued, so it was added through the internal `Testers` group's `Add Build to Group` control; App Store Connect then showed version 1.0 (10) as `Testing` in that group.
- Action: Keep `INFOPLIST_KEY_ITSAppUsesNonExemptEncryption = NO` in both app configurations and verify the generated Release plist contains Boolean false. Reassess the declaration when adding encryption or third-party libraries; otherwise each upload can require the same manual questionnaire.
- Confidence: high

**2026-11-23 — Visual backhand onboarding**
- Observation: The original setup help depended on text and an arm diagram that stayed empty until tracking worked. The in-app guide now shows camera placement, ready/checkpoint examples, the required ready–backswing–forward sequence, and a same-target sound-off/on trial, with distinct live countdown and paused-video instructions. Opening it pauses practice; changing guide steps resets scroll position. Both focused UI checks and the iPhone Release build passed.
- Action: Keep the guide reachable above the preview and the pose examples beside calibration controls. Update these visuals alongside any calibration or cue-meaning changes; continue treating the illustrations as examples of the player's own reference, not ideal joint angles or evidence of detection accuracy.
- Confidence: high

**2026-11-30 — Racket Core ML conversion**
- Observation: The fully FP16 RacketVision landmark export compiled, but its native output had zero y coordinates and confidence on real racket crops. Mixed precision with FP32 for the SimCC head matched FP32 coordinates on all 25 labeled crops.
- Action: Preserve mixed precision in the racket exporter and check native prediction values on real crops after changing conversion settings. Keep the two downloaded model packages local while checkpoint redistribution terms are unspecified.
- Confidence: high

**2026-11-30 — Racket tracking clip check**
- Observation: Across the first 25 visible online frames, accurate overlays rose from 10 with the full tracker to 22 with hand-labeled crops. Backhand volleys went from 0/6 to 4/6, so crop selection explains much of the overall gap and the landmark model still misses on some backhand volleys.
- Action: Measure full-frame accuracy and reference-crop accuracy separately when testing a new racket detector. Include normal-speed side-oblique volleys before judging court readiness.
- Confidence: high

**2026-11-30 — Racket TestFlight confirmation**
- Observation: Ranking four racket crops improved the first clip set from 10/25 to 17/25 but improved the independent 720p outdoor set only from 13/25 to 15/25. On that new set the landmark model scored 3/6 on forehands even with reference crops. Apple's licensed box model could locate rackets but its box-and-wrist estimate scored 0/25 on the first set.
- Action: Require a redistributable tip-and-grip model that passes normal-speed forehand clips as well as volleys. Avoid promoting the four-crop experiment or substituting box geometry based on the first clip set.
- Confidence: high

**2026-11-30 — Racket crop recovery**
- Observation: Replacing the original selector with wider crops improved the development sets but dropped separate forehands from 9/21 to 8/21. Running wider crops only after an original miss and requiring two crops to agree raised those forehands to 11/21. Exact Swift replay preserved all original overlays.
- Action: Keep original detections ahead of bounded recovery. Compare newly drawn overlays and changes to existing coordinates separately on new clips before adopting a replacement selector.
- Confidence: high

**2026-11-30 — Custom racket landmark training**
- Observation: A compact 2D heatmap model trained from scratch on synthetic rackets and 50 practice frames scored 3/21 on separate forehands with reference crops. Partially labeled RacketVision images raised it to 5/21, while the current model scored 15/21 with reference crops.
- Action: Use separately recorded forehands to select the landmark model. Keep left-out recording results alongside development scores when scaling up real training data.
- Confidence: high

**2026-11-30 — Racket grip refinement**
- Observation: The stringbed-bottom landmark from the existing model pass corrected three UGA grip estimates and two distinct CalTennis frames across centered and wide views. All previously accurate overlays stayed within tolerance. A motion-only fallback at 30 analyzed fps added one correct and eight wrong overlays on separate forehand clips, with three more ambiguous.
- Action: Keep the measured tip and use same-frame stringbed geometry to refine an accepted grip. Verify geometry in source pixels and count misplaced overlays on the full video when considering a fallback that fills misses.
- Confidence: high

**2026-11-30 — Replaying racket crop changes**
- Observation: On 30 fresh Mendeley frames the native Core Image player-crop retry recovered two rackets without adding a wrong overlay. The same crop geometry saved through Pillow produced two additional wrong overlays. On 21 separately selected hard misses the native retry added two correct and two misplaced overlays.
- Action: Replay the exact Core Image crop and pose pipeline on separate misses before enabling a recovery. Keep the original source frame and timestamp as the reference for both implementations.
- Confidence: high

**2026-11-30 — Racket player selection and trails**
- Observation: When the Washington State hitter turned side-on, shoulder width favored the waiting coach. Arm extension recovered three successive frames of that volley. At the next frame, selection moved 408 pixels between players in 33 ms. Seven later held-out frames from the same lesson all remained misses, even though four had an accurate racket when replayed with individual players' wrists.
- Action: Check player selection separately from landmark placement in multi-person footage. Use shoulder motion to split the tip trail on a player change, and count each distinct stroke when reporting improvements.
- Confidence: high

**2026-11-30 — Training racket endpoints on practice footage**
- Observation: The independent DINOv2 model trained on 408 racket annotations placed eight additional overlays correctly across 124 held-out frame views with RF-DETR. It also added eleven misplaced overlays and six false overlays on empty-handed footage. Hidden handles in the COCO and player-action sets have different levels of uncertainty.
- Action: Keep directly visible butts, hand-estimated butts and unknown handles distinct in the training labels. Compare placement, misses and false overlays on the same full frames when changing the training data.
- Confidence: high

**2026-11-30 — Exporting the independent endpoint model**
- Observation: Fusing the 32×32 heatmap decoder into the FP16 Core ML graph returned zero y and confidence on the Mac accelerator. CPU-only inference on the same crop produced both coordinates. Exporting raw heatmaps and decoding the local peak in Swift reproduced the PyTorch RF-DETR result of 39 accurate, 22 misplaced and 63 missed frame views.
- Action: Check both coordinates and the peak probability on an actual native crop with default Core ML compute units before benchmarking a replacement. Preserve the array strides and use the same 3×3 neighborhood as the training evaluator.
- Confidence: high

**2026-11-30 — Shipping the trained racket detector**
- Observation: Accelerating RF-DETR with mixed-precision activations changed three correct clip outcomes. Storing its weights in FP16 while retaining FP32 computation on CPU/GPU reproduced all 249 reference decisions with a 61 MB weight file. The final integrated Mac replay scored 17/29 on decoded MIT PNGs, 16/29 when AVAssetReader decoded the original MP4s and 46/124 across the harder frame views.
- Action: Replay the actual image-input Core ML packages and the app's Swift preprocessing on the labeled frames after changing RF-DETR precision. Check the compressed file size and the individual frame outcomes before selecting the release package.
- Confidence: high

**2026-12-01 — Live racket latency and update rate**
- Observation: On the M5 Pro, build 12 completed 95% of warmed 720p side-view analyses within 34 ms and drew about 21 rackets/s. On the wide 60 fps clip it completed 95% within 33 ms but drew only 2.3 rackets/s. Its first cold MIT overlay arrived after 1.91 s, and its old FPS counter counted misses.
- Action: Measure frame age and fresh overlay rate together on paced clips and on the iPhone. Use the capture session clock for camera age, and measure first overlay separately from warmed frames.
- Confidence: high

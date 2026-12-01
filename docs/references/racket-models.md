# Local racket-model setup

## Bundled experimental tracker

The Racket drill uses a full-frame RF-DETR Seg Nano detector and a DINOv2-Small landmark model trained for Tennis Trainer. Both Core ML packages ship with the app. The detector examines up to two racket boxes near the selected player's wrists at two crop sizes. The landmark model locates the tip and handle in each crop, and its silhouette output checks for a racket along the predicted line. The same models run in the camera, video playback and paused-frame inspection. Both upstream model families use the Apache 2.0 license. [RF-DETR license](https://github.com/roboflow/rf-detr#license) · [DINOv2](https://github.com/facebookresearch/dinov2) · [Training sources and annotations](racket-training-labels.json)

The box detector was fine-tuned on 625 Open Images photos and 62 licensed practice-video frames. The endpoint model used the 408 earlier annotations and 490 additional Open Images racket masks. A reviewer checked 108 of the mask-derived tips against the photos and marked the handle butt in 17 clearly visible and 91 hand-obscured examples. The other 382 supplied weak tip supervision only. An independent set of 150 photos from different photographers was used to select the box checkpoint. [Open Images](https://storage.googleapis.com/openimages/web/download_v7.html)

### Clip results for the experimental build

The following replay ran the app's Swift detector, both bundled Core ML models and actual Vision body poses on the Mac. A correct overlay requires both endpoints within 15% of the marked racket length and the directed shaft angle within 15°. A misplaced overlay meets the detector's drawing threshold but fails that geometric check.

| Sample | Correct | Misplaced | Missed |
| --- | ---: | ---: | ---: |
| Development groundstrokes and volleys, 50 frames | 41 | 6 | 3 |
| Held-out practice and wider court footage, 124 frame views | 46 | 16 | 62 |
| Additional MIT groundstrokes, 29 gradable PNG frames | 17 | 6 | 6 |
| Same 29 timestamps decoded from the original MP4s by AVAssetReader | 16 | 7 | 6 |

The 124 views represent 103 distinct timestamps, including 21 evaluated both wide and player-centered. The app drew an overlay on 8 of 96 separate no-racket controls. Of 42 frames sampled from six swings in the additional MIT videos, 13 had insufficient endpoint visibility to grade. The app drew a racket in three of those 13. On the 29 gradable frames, the local research prototype scored 16 correct, six misplaced and seven missed. Across the harder 124-view set, it scored 61 correct, 26 misplaced and 37 missed. [MIT groundstroke and volley clips](https://ocw.mit.edu/courses/pe-710-tennis-spring-2007/pages/video/) · [Source timestamps and manual labels](racket-practice-labels.json)

On the iPhone 17 Pro simulator, both models ran on all 320 checked frames with saved same-frame Vision joints. All 124 held-out, 96 negative and 42 new MIT frame outcomes matched the Mac. One UGA development frame changed from a miss to a misplaced overlay. The native video replay on the Mac moved one MIT forehand outside the placement tolerance.

The shipped proposal model stores weights at half precision and computes with full-precision activations. The app uses CPU and GPU compute for that model. In native replay the compressed model preserved all 249 outcomes from the full-precision box reference across the 124 practice views, 96 controls and 29 gradable MIT groundstroke frames. On the Mac, the app's pose-plus-detector p95 was 21–29 ms across cohorts. Live iPhone performance and the 80% per-stroke target remain unverified for this experimental build.

### Live tracking latency

Two native M5 Pro runs fed the original MP4 frames to build 12’s Swift analysis scheduler at their recorded timestamps. The scheduler dropped arrivals while a frame was in flight and published results on the main queue. The warm p95 below measures frame arrival through publication across all admitted frames after the first startup frame. The update rate counts each fresh overlay published, including misplaced ones. The elapsed time for that rate includes startup.

| Footage | Source fps | Warm p95 | Fresh overlays/s | Longest gap between overlays |
| --- | ---: | ---: | ---: | ---: |
| UGA side-view forehand, 720p | 24 | 33–34 ms | 21.2–21.4 | 468 ms |
| MIT forehand and backhand practice | 15 | 41–44 ms | 10.3–12.1 | 999 ms |
| CalTennis wide match view, 1080p | 60 | 30–33 ms | 2.3 | 573 ms |

The first visible MIT forehand overlay took 1.91 seconds on the first launch and 0.37 seconds on the repeat. Most of the first launch’s initial frame time was spent in the detector’s first invocation. A second pair of runs with capture-age handling and early expiry checks produced 21.1–21.4 overlays/s on UGA and 2.3–2.7/s on CalTennis. All four replays graded the same 16 of 29 MIT rackets correctly. These measurements exclude physical camera delivery and screen presentation. [UGA practice footage](https://open.online.uga.edu/tennis/chapter/forehandandbackhand/) · [MIT practice footage](https://ocw.mit.edu/courses/pe-710-tennis-spring-2007/pages/video/) · [CalTennis](https://huggingface.co/datasets/demalenk/caltennis)

Selecting Racket now starts loading the active source’s models on its analysis worker. In a separate MIT forehand replay, the first launch spent 1.64 seconds loading in the background. With capture started after loading finished, the first line appeared 0.38 seconds after the first delivered frame, or 2.02 seconds after drill selection. A cached repeat spent 38 ms loading and drew the first line 0.42 seconds after selection.

In Live Camera → Racket, **Frame age (p95)** measures the time from the camera sample’s timestamp to its result on the main thread for completed analyses in the preceding second. Misses and late completions count. A dash means that window had no usable capture timestamps. **Fresh overlays/s** counts new lines accepted for display in the same window. Both readings can be taken on the tester’s own iPhone. The 125 ms expiry uses capture time when available and falls back to callback time if the session clock is unavailable.

## Local research baseline and earlier clip trials


The earlier local prototype uses RacketVision's tennis racket detector and its top and handle landmarks. The published checkpoint repository leaves redistribution terms unspecified. Treat the packages as local evaluation assets and keep them out of shared app builds until those terms are confirmed. [RacketVision](https://github.com/OrcustD/RacketVision) · [Published checkpoints](https://huggingface.co/linfeng302/RacketVision-Models)

Run the commands below from the Tennis Trainer repository on macOS with Python 3.11.

```sh
racket_work=$(mktemp -d)
python3.11 -m venv "$racket_work/env"
source "$racket_work/env/bin/activate"
pip install 'setuptools==80.9.0' 'torch==2.5.1' 'torchvision==0.20.1' 'coremltools==8.3.0' \
  'numpy<2' 'opencv-python==4.11.0.86' 'mmengine==0.10.7' 'mmcv-lite==2.1.0' \
  'mmdet==3.3.0' scipy xtcocotools json-tricks munkres pillow matplotlib
pip install --no-deps 'mmpose==1.3.2'

git clone https://github.com/OrcustD/RacketVision.git "$racket_work/RacketVision"
git -C "$racket_work/RacketVision" checkout c44af2a08524d3cb54d818f19686f4cdea4d2793
racket_source="$racket_work/RacketVision/source/RacketPose"
racket_checkpoints=https://huggingface.co/linfeng302/RacketVision-Models/resolve/a3760773233a0988c9605259743fbdd87c59d3a3/checkpoints
mkdir -p "$racket_source/checkpoints"
for checkpoint in epoch_300.pth best_PCK_epoch_90.pth; do
  curl -fL "$racket_checkpoints/$checkpoint" -o "$racket_source/checkpoints/$checkpoint"
done
python scripts/export_racket_models.py --mmcv-lite --source "$racket_source"
```

The exporter verifies both checkpoint hashes and loads just the tensor weights. It exports a single landmark pass per crop using half precision for convolutions and full precision for the attention and keypoint calculations. For a local baseline comparison, use a development checkout without the bundled trained pair. Xcode can compile the two gitignored packages under `Tennis Trainer/Models` in Debug builds. Release builds exclude those research packages.

## First clip check

The final Core ML models ran on 29 manually labeled online frames on macOS. A correct overlay placed both endpoints within 15% of projected racket length and the grip-to-tip axis within 15°. The reference-crop run used the hand labels to center the racket crop and bypassed racket detection and wrist association.

| Stroke | Full tracker | Reference crop |
| --- | ---: | ---: |
| Forehand | 4/7 | 7/7 |
| Two-handed backhand | 4/6 | 5/6 |
| Forehand volley | 2/6 | 6/6 |
| Backhand volley | 0/6 | 4/6 |
| Total visible frames | 10/25 | 22/25 |

The full tracker drew a false overlay on one of four negative frames. The 320×240 clips mix outdoor feeds, front-view volleys, and side-oblique instructional footage. The pilot gate remains unmet. Live camera timing and accuracy on the practice iPhone remain unmeasured. [Forehand](https://commons.wikimedia.org/wiki/File:Drive_con_pelota.ogv) · [Two-handed backhand](https://commons.wikimedia.org/wiki/File:Reves_dos_manos_con_pelota.ogv) · [Outdoor volleys](https://commons.wikimedia.org/wiki/File:Volea_con_pelota.ogv) · [Instructional volleys](https://commons.wikimedia.org/wiki/File:EVD-tenis-004.ogv)

## TestFlight clip check

Four new 720p outdoor clips from the University of Georgia covered normal-speed groundstrokes and both volleys. The 25 visible frames and four negative frames were labeled before running either tracker. All four clips use the same player and racket. [Groundstrokes](https://open.online.uga.edu/tennis/chapter/forehandandbackhand/) · [Volleys](https://open.online.uga.edu/tennis/chapter/volley/)

| Stroke | Current tracker | Four-crop experiment | Reference crop |
| --- | ---: | ---: | ---: |
| Forehand | 1/6 | 1/6 | 3/6 |
| Two-handed backhand | 3/6 | 4/6 | 6/6 |
| Forehand volley | 4/6 | 5/6 | 5/6 |
| Backhand volley | 5/7 | 5/7 | 7/7 |
| Total visible frames | 13/25 | 15/25 | 21/25 |

Both trackers drew zero overlays on the four negative frames. The experiment ranked four possible racket crops using the wrist location and landmark confidence. It improved the first clip set from 10/25 to 17/25, but the smaller gain on the new clips left three strokes below the 80% target. Providing reference crops recovered six of the experiment's ten misses. Three forehands and one forehand volley still missed with the reference crop.

Apple's MIT-tagged YOLOv3 box model scored 13/25 on the same new clips when paired with the research landmark model. Estimating the tip and grip from those boxes and the wrists alone scored 0/25 on the first clip set. The four-crop experiment also scored 4/10 on a separate wider-framed forehand sample. [Apple YOLOv3](https://huggingface.co/apple/coreml-YOLOv3/blob/main/YOLOv3Int8LUT.mlmodel) · [Wide-framing sample source](https://data.mendeley.com/datasets/75m8vz7jr2/4)

The RacketVision checkpoint repository still publishes no redistribution terms. The upstream request for permission to distribute these exact checkpoints in Core ML form is open and unanswered as of November 30, 2026. The published checkpoints remain local research assets. The bundled tracker uses the independently trained models described above. [Checkpoint listing](https://huggingface.co/linfeng302/RacketVision-Models) · [Upstream licensing issue](https://github.com/OrcustD/RacketVision/issues/3)

## Recovering missed rackets

The app now tries wider racket crops after the original detector returns no landmarks. It reuses the same box inference and requires two distinct crops to agree on the grip and tip. A successful original overlay bypasses recovery.

| Labeled clips | Original detector | With recovery |
| --- | ---: | ---: |
| Separate 60 fps forehand clips | 9/21 | 11/21 |
| UGA outdoor clips | 13/25 | 14/25 |
| Commons development clips | 10/25 | 15/25 |

The forehand set uses five previously unused clips, reframed consistently within each camera setup, with labels across the takeback, forward swing, and follow-through. On exact Swift/Core ML replay, every original overlay stayed identical. Recovery added eight correct overlays across the three sets and one mislocalized overlay on a visible Commons frame. The eight labeled negative frames from UGA and Commons retained their previous false-overlay count of one. This trial fell below the 80% per-stroke target. The recovery path raised warm Mac detector p95 to 21–25 ms across the development sets, up from about 12 ms, excluding body pose. [Forehand source clips](https://data.mendeley.com/datasets/75m8vz7jr2/4)

A compact 2D heatmap model trained from scratch on synthetic rackets and 50 labeled practice frames scored 3/21 on the separate forehand frames with reference crops. Including partially labeled RacketVision images raised it to 5/21. The existing landmark model scored 15/21 with the same reference crops and its normal confidence threshold. [Research training images](https://huggingface.co/datasets/linfeng302/RacketVision)

A 2D heatmap head trained on the existing backbone with 81 labeled practice frames and 784 additional research frames scored 20/25 on Commons and 17/25 on UGA in exact Core ML replay. Both sets contributed training examples. It scored 10/21 on the separate forehand clips, compared with 11/21 for the app's recovery path.

## Fixed-camera practice at 60 fps

Three players in one CalTennis practice session supplied three previously unused strokes. Seven frames per stroke were hand-labeled from the forward swing or takeback through follow-through, before running the models. Each comparison uses the same source pixels and manual endpoints. The player-centered column uses a fixed 880×900 crop for the whole stroke. The wide column uses the original 1920×1088 frame. [Source and terms](https://huggingface.co/datasets/demalenk/caltennis) · [Session viewer](https://huggingface.co/spaces/demalenk/caltennis-preview-viewer) · [Frame timestamps, crop bounds and endpoint labels](racket-caltennis-labels.json)

| Stroke | Player-centered, previous → refined | Wide, previous → refined |
| --- | ---: | ---: |
| Two-handed backhand | 2/7 → 3/7 | 0/7 → 0/7 |
| Low one-handed backhand | 5/7 → 5/7 | 3/7 → 4/7 |
| Forehand slice | 6/7 → 6/7 | 1/7 → 1/7 |
| All visible frames | 13/21 → 14/21 | 4/21 → 5/21 |

Both versions met the endpoint and angle tolerances on one of the three labeled contact frames in the player-centered view, and zero in the wide view. The two corrected frames came from different strokes. The small sample limits the results to these recordings.

A causal optical-flow trial used 427 consecutive frames from the five Mendeley forehands. At every second frame (about 30 fps), filling misses using motion near the racket recovered one accurate overlay, added eight wrong overlays, and produced three whose endpoints were ambiguous on manual review. It added zero correct overlays on the original 21-frame benchmark. The app continues to clear misses.

## Refining the grip from the stringbed

The exporter now keeps all five landmark outputs from the same model pass. The app uses the projected stringbed length to estimate the butt of the handle. Across 849 training examples with measurable stringbeds, the median tip-to-butt distance was 1.88 times the tip-to-stringbed-bottom distance. The detector blends that estimate with the measured grip when both agree on the shaft direction and the nearest wrist. Older two-point packages retain their original behavior.

On the original three sets, this correction moved UGA from 14/25 to 17/25 and kept Commons at 15/25 and Mendeley at 11/21. The method corrected three misplaced overlays in UGA, one each on a forehand, a two-handed backhand, and a backhand volley. The eight negative frames retained one false overlay. Across those sets and both CalTennis views, some individual grips moved farther from the reference, but every previously accurate overlay stayed within tolerance.

A separately trained DINOv2 landmark model scored 17/21 on the Mendeley forehands when supplied hand-labeled racket crops. With the app's box detector and full-precision Core ML export, it scored 8/21 on Mendeley and 8/21 on player-centered CalTennis. The app uses the stringbed refinement. [DINOv2 small weights](https://huggingface.co/facebook/dinov2-small) · [RacketVision training labels](https://huggingface.co/datasets/linfeng302/RacketVision)

## Contact frames and empty-handed players

The following clips were labeled before replaying the stringbed refinement with the original player selection. The two volley sources show different players. Five frames per stroke span approach, the frame closest to contact, and follow-through. Adjacent frames in these short sequences share much of the same motion. All results use the full pose and racket pipelines on macOS. [Frame references and source timestamps](racket-practice-labels.json)

| Footage | Visible frames | Accurate | Misplaced | Missing | Closest frame to contact |
| --- | ---: | ---: | ---: | ---: | ---: |
| MIT forehand volleys, fixed camera | 15 | 11 | 3 | 1 | 2/3 |
| MIT backhand volleys, fixed camera | 15 | 9 | 5 | 1 | 1/3 |
| Washington State forehand volleys, slight pan, coach beside player | 10 | 1 | 6 | 3 | 0/2 |
| Mendeley forehands, five indoor and outdoor recordings | 30 | 13 | 4 | 13 | Unscored |

The previous grip estimate also scored 20/30 on MIT. It scored 2/10 on Washington State, where the stringbed refinement moved one grip outside the tolerance. In the second Washington State volley the overlay followed a neighboring player's racket. The published clips and their original camera framing are available from [MIT OpenCourseWare](https://ocw.mit.edu/courses/pe-710-tennis-spring-2007/pages/video/) and [Washington State University](https://www.youtube.com/watch?v=au0gVW561aQ).

The Mendeley set contains 12 frames from two previously unused recordings and 18 fresh timestamps from three previously reviewed recordings. A native retry that cropped around one distant player and reran both pose and racket inference recovered two of the latter 18 frames. On 21 separate hard misses it added two correct and two misplaced overlays in the player-centered view. In the wide view of the same frames it added one misplaced overlay. The app keeps the original miss behavior. [Mendeley source](https://data.mendeley.com/datasets/75m8vz7jr2/4)

On 24 additional frames where a foreground tennis player's racket was parked or fully occluded, the detector drew once, on the empty-handed player's arm. It drew on four of 53 distractor frames and zero of 19 framing and empty-court controls. Three distractor overlays followed badminton rackets. The two tennis warm-up clips share a player and the four indoor occlusion frames belong to the same follow-through. [Warm-up footage](https://www.pexels.com/video/a-man-warming-up-for-a-tennis-practice-4902162/) · [Frame references](racket-practice-labels.json)

Fine-tuning a DINOv2 head on actual proposed boxes raised the development scores to 18/25 and 19/25. It scored 7/21 on the separate Mendeley forehands and 2/21 on centered CalTennis. Another model used racket masks and a wrist prior from 206 screened COCO examples. Its scores on those same two evaluation sets were 10/21 and 7/21. Mirrored keypoint inference and a motion-based correction of existing overlays also failed to improve the independent volley checks.

## Selecting a player beside a coach

Turning sideways narrows the visible span between a hitter's shoulders. In the Washington State drill, the original selector chose the broader coach. The app now uses shoulder-to-hip length to identify two people at a comparable distance. A player can take precedence when one arm reaches clearly beyond the torso and both of the other player's visible arms show appreciably less extension. This uses the existing Vision pose request.

| Verification footage | Original selection | With arm extension |
| --- | ---: | ---: |
| Washington State, two volleys used to develop the rule | 1/10 | 4/10 |
| CalTennis, original wide view | 5/21 | 6/21 |
| Washington State, two additional volleys held out from development | 0/7 | 0/7 |
| Wayzata doubles, previously unused live point, near hitter | 4/6 | 4/6 |
| Same Wayzata point, far hitter | 0/6 | 0/6 |

Three corrected frames belong to one Washington State volley, including the frame closest to contact. The CalTennis gain was one two-handed backhand frame. On the two additional Washington State strokes, running the detector separately on every visible person's wrists yielded an accurate racket for at least one person in four of the seven frames. The automatic selector missed all seven. In the Wayzata far-side volley, the racket measured 19–26 pixels at the native resolution. One overlay remained on the previous near-side player. The final selector preserved all eight previously reported clip cohorts' accurate overlays and the false-overlay counts on all 96 negative checks. [Washington State lesson](https://www.youtube.com/watch?v=au0gVW561aQ) · [Wayzata point](https://archive.org/details/ccxnewsmn-Wayzata_Boys_Tennis_-_Dhiren_Akkina_and_Jack_Bomier_s_Volley_Point) · [Frame references](racket-practice-labels.json)

The live and playback trails also start afresh when the selected shoulders jump between people. On the Washington State clip this prevented a line between rackets 33 ms apart when the selected player's shoulder midpoint jumped 408 pixels. Across 141 consecutive solo practice frames, all 50 previously connected steps stayed connected.

## Independently trained endpoint models

A DINOv2-small endpoint model was fine-tuned on 408 racket annotations from 223 COCO photos, 115 player-action images and 62 timestamps in seven forehand videos. The training record distinguishes the 100 handle positions estimated under a hand from the directly marked butts. Estimated handles received 42% of the direct-label weight. An unknown handle contributed zero positional or absence loss. The model used 756 distinct crops proposed by RF-DETR on the training frames. [Training labels, source credits and coordinates](racket-training-labels.json) · [DINOv2-small weights](https://huggingface.co/facebook/dinov2-small) · [COCO terms](https://cocodataset.org/dataset/termsofuse.htm)

The comparison covered 103 source frames from separate recordings. Evaluating a second framing of 21 CalTennis frames brought the total to 124 frame views. For the two DINOv2 rows, RF-DETR supplied full-frame boxes and the landmark model could recenter once. The earlier model ran in PyTorch on native Core Image crops. The expanded model ran with Core ML and a Swift heatmap decoder on the Mac. The same wrist association and acceptance thresholds applied to both. An iPhone 17 Pro simulator replay of the expanded endpoint model matched the Mac RF-DETR counts in the table. Both replays used the same saved full-frame detector proposals and poses.

| Tracker | Accurate / 124 | Misplaced | Missed | False overlays / 96 negative frames |
| --- | ---: | ---: | ---: | ---: |
| Earlier independently trained model | 31 | 11 | 82 | 11 |
| Expanded training set, Core ML | 39 | 22 | 63 | 17 |
| Current app with local research models | 61 | 26 | 37 | 5 |

With Apple's box detector, the expanded model scored 29 accurate, 15 misplaced and 80 missed in native replay, with three false overlays on the negative frames. The iOS simulator scored 30 accurate, 14 misplaced and 80 missed with the same three false overlays. The expanded model with RF-DETR reached 13/30 on fresh Mendeley forehands and 19/30 on MIT volleys. It reached 3/21 on centered CalTennis and 2/21 on the wide view. The corresponding local app results were 13/30, 20/30, 14/21 and 6/21. The two trackers placed different forehand frames correctly.

The Core ML endpoint package takes a 256×256 RGB racket crop and returns two 32×32 heatmaps. The Swift decoder reads each channel's maximum, averages positions in its 3×3 neighborhood and computes the peak probability across the full channel. This FP16 export reproduced the PyTorch full-frame RF-DETR totals. An earlier export that computed all coordinates inside the model returned zero y and confidence values on the Mac accelerator and abstained on every frame. The working export's landmark inference had a 2.5 ms median and 3.1 ms p95 on the Mac, excluding box detection, pose, crop rendering and CPU decoding. End-to-end iPhone timing remains unmeasured.

An experimental model trained on 2,096 publisher-annotated RacketVision pairs scored 95/124 on hand-centered crops. Further training on native detector crops yielded 44/124 with full-frame RF-DETR proposals. In a separate 30-frame multi-person check, supplying the correct person's pose still yielded the same 11 accurate overlays as the app. A fixed crop around both players on the 23 CalTennis frames let Vision find both people in every frame. Supplying the marked hitter then raised the result from 2/23 to 7/23. The recordings expose failures in both locating the racket and choosing the hitter. [Frame references and supplementary crops](racket-practice-labels.json) · [RacketVision dataset](https://huggingface.co/datasets/linfeng302/RacketVision) · [CalTennis](https://huggingface.co/datasets/demalenk/caltennis) · [Maple Grove point](https://archive.org/details/ccxnewsmn-Maple_Grove_Girls_Tennis_-_Char_Bakke_Volley_Winner)

# Similar photos: calibration

Thresholds for the Match control (PLAN 4.4, step 5), measured on the fixture set. They hold for Vision's
`GenerateImageFeaturePrintRequest` revision 2 only (`SimilarPhotos.revision`). The test
`thresholdsMatchTheNewestVisionRevision` fails when macOS offers a newer revision; measure again before adopting it.

| Match | Largest distance that counts as similar |
|---|---|
| Stricter | 0.18 |
| Balanced | 0.25 |
| Looser | 0.36 |

Changed in 0.1.1. The first real Photos library (0.1.0, at 0.25 / 0.36 / 0.45) gave 8,466 groups at Balanced, many of
them different shots of one scene (a couple posing, a child, a dog), up to 35 photos a group. The fixture figures
below were measured at the old steps: 0.36 is exact on the drawn set and is now Looser; Balanced leaves out some
5 % crops. Real figures still need a by-hand set.

Distance is Euclidean between the 8-bit prints (see below).

## Fixture
`PhotoFixture.make` draws scenes with Core Graphics: a gradient sky, 5 to 18 shapes (discs, blocks, bars, rings) and
dots for texture, all varied per scene. Every scene is written six times, and the six must group:
- original, 2048 × 1536 JPEG, quality 0.9;
- half size, JPEG 0.85;
- recompressed, JPEG 0.35;
- HEIC, quality 0.8;
- cropped 5 % (2.5 % from each side);
- brighter (12 % white over the picture).

Photos that must not join any group:
- a second shot of 100 of the scenes: same sky and colours, every shape moved;
- 100 unrelated scenes.

`photos-2k` is 300 scenes × 6 + 100 second shots + 100 unrelated = 2,000 photos. Capture dates are 5 minutes apart, so
neighbours are always time candidates and the threshold, not the windowing, has to keep them apart.

## Measured
`PhotoBench.calibrate` scores every pair of `photos-2k` (about 2 million pairs).

| Threshold | Pair precision | Pair recall |
|---|---|---|
| 0.20 | 1.000 | 0.833 |
| 0.25 | 1.000 | 0.950 |
| 0.30 | 1.000 | 0.982 |
| 0.35 | 1.000 | 0.995 |
| 0.40 | 0.995 | 0.999 |
| 0.45 | 0.742 | 1.000 |
| 0.50 | 0.199 | 1.000 |

- Largest distance from a group's keeper to a member: 0.341. Grouping checks every member against the keeper, so this
  is the figure Balanced has to cover.
- Largest distance between two copies of a scene: about 0.42, the cropped copy against the HEIC or half-size copy.
  Neither of those is the keeper in the fixture.
- Smallest distance to a second shot: 0.367. Smallest between unrelated scenes: 0.372.
- So Balanced sits in the gap between 0.341 and 0.367. That margin is narrow. It is a property of the synthetic set:
  drawn scenes look more alike than real photos do.

Groups per Match step on `photos-2k` (300 expected):

| Match | Groups equal to the expected file | Missing | Extra |
|---|---|---|---|
| Stricter | no | 27 | 28 (the expected groups, split: mostly the cropped copy left out) |
| Balanced | **yes** | 0 | 0 |
| Looser | no | 6 | 6 (a second shot joins its scene) |

The test fixture (8 scenes at 1600 px, another size from the same generator) also groups exactly at Balanced.

## The two verify items of 4.4
1. **Element count: 768** 32-bit floats per print, for revision 2.
2. **Quantised distance against the original.** Each print is stored as 768 `Int8` values and one `Float` scale (the
   largest absolute element / 127), 772 bytes. Over the 2 million pairs the largest difference between the 8-bit and
   the float distance is 0.027. The pairs that change side of a threshold are few and all sit at it: 20 at 0.25, 5 at
   0.35, 9 at 0.40 (of about 2 million). The ordering is kept where it matters, so the `Float16` fallback is not needed.
   Memory for 100,000 prints with their paths and grouping: 68 to 72 MB (budget 150 MB).

## By hand, still to do
Run a real photo folder with bursts and judge the three steps (PLAN phase 7). Real photos are expected to sit further
apart than the drawn ones; if a real set shows false groups at Balanced, lower it and record the set's figures here.

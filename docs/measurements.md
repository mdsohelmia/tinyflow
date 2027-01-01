# Measurements

2027-01-02, Apple M4 (4 performance cores), 16 GB, macOS 27.3, release build of the app.

| Metric | Target | Measured | Met |
|---|---:|---:|---|
| Shortcut to HUD visible | under 100 ms | not measured yet | |
| Shortcut to first audio buffer | under 150 ms | not measured yet | |
| Idle CPU | near zero | 0.01 s of CPU time in 30 s | yes |
| App size without models | under 50 MB | 2.0 MB | yes |
| Memory at launch, no model loaded | | 17 MB | |
| Memory while dictating | under 200 MB | not measured yet | |
| Memory after 5 idle minutes | | not measured yet | |
| Stop to inserted text, 10 s and 60 s | report only | not measured yet | |

## Recognition speed

From `TINYFLOW_BENCHMARK=1 swift test --filter finalPassTimings`: a short synthetic clip repeated to length, five runs each.

| Model | Load | Final pass, 10 s | Final pass, 60 s |
|---|---:|---:|---:|
| Bangla / mixed | 135 ms | 149 to 221 ms | 2041 to 2300 ms |
| English | 140 ms | 104 to 111 ms | 501 to 543 ms |

The design expected 1 to 2 seconds for 60 seconds of speech. Bangla took slightly longer than that here.

No accuracy benchmark has been run.

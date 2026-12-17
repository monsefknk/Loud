# Loud — how loud is it, really?

[![CI](https://github.com/monsefknk/Loud/actions/workflows/ci.yml/badge.svg)](https://github.com/monsefknk/Loud/actions/workflows/ci.yml)
![Swift 6](https://img.shields.io/badge/Swift-6-orange)
![macOS 13+](https://img.shields.io/badge/macOS-13%2B-blue)
![License: MIT](https://img.shields.io/badge/license-MIT-green)

Loud measures the loudness of any audio or video file the way streaming services and broadcasters do, following ITU-R BS.1770 and EBU R 128. It then tells you what Spotify, YouTube, Apple Podcasts and EBU R 128 will make of the file.

![loud on a podcast episode](screenshots/report.png)

<!-- GIF placeholder: loud on a folder of exports, then --check podcasts -->

## Why

Every major platform turns audio up or down to its own loudness target. That has three consequences:

- **A master louder than the target gets turned down.** It plays no louder than anyone else's, and it lost its dynamics for nothing.
- **A podcast that's too quiet sounds weak** next to the one before it.
- **Peaks that look safe in your editor can clip** once the file becomes AAC or MP3. The real waveform swings higher *between* the samples, and only a true-peak meter sees that.

Loud answers all three in a fraction of a second, from the command line.

## Features

- **The numbers that matter:**
  - Integrated loudness, gated as in BS.1770-4.
  - Loudness range, per EBU Tech 3342.
  - True peak, by 4× oversampling.
  - The loudest 3 seconds and the loudest 0.4 seconds.
- **Any file macOS can play:** WAV, AIFF, CAF, MP3, AAC/M4A, Apple Lossless, FLAC, MOV and MP4. For a video, Loud measures its first audio track.
- **Platform targets with their sources.** Spotify, YouTube, Apple Podcasts and EBU R 128. For each one, Loud says whether the platform will turn the file down, how far it is from a delivery spec, and whether its true peak is too high.
- **`--check` for scripts.** `loud --check podcasts *.m4a` exits with code 1 unless every file is ready.
- **Several files at once.** Loud measures them in parallel and prints one line per file.
- **`--json`** for everything above.
- **Fast.** The audio of a 55-second 1080p video takes 0.15 s on a MacBook Air.
- **Checked against the standard:**
  - It passes the EBU's minimum-requirements tests (see [Accuracy](#accuracy)).
  - On real files, it matches ffmpeg's `ebur128` filter.

![loud --check on three files](screenshots/check.png)

## Install

With [Homebrew](https://brew.sh):

```bash
brew install monsefknk/tap/loud
```

Or download `loud-macos-universal.tar.gz` from the [latest release](https://github.com/monsefknk/Loud/releases/latest), then:

```bash
tar -xzf loud-macos-universal.tar.gz
sudo mv loud /usr/local/bin/
```

If macOS refuses to run it (it isn't notarized), clear the download flag:

```bash
xattr -d com.apple.quarantine /usr/local/bin/loud
```

You can also [build from source](#build-from-source).

## Usage

```bash
loud episode.m4a                        # the full report, with every target
loud exports/*.mp4                      # one line per file
loud --check podcasts episode.m4a       # exit 1 unless it's ready for Apple Podcasts
loud --check -18 voiceover.wav          # any level of your own, ±1 LU
loud --json master.wav | jq .report     # for scripts
```

### Targets

| Target | Loudness | True peak | Where the numbers come from |
|---|---|---|---|
| `spotify` | −14 LUFS; Spotify adjusts every track to it | −1 dBTP; −2 dBTP for masters louder than −14 LUFS | [Spotify for Artists: Loudness normalization](https://support.spotify.com/us/artists/article/loudness-normalization/) |
| `youtube` | about −14 LUFS | −1 dBTP | YouTube doesn't publish a number. −14 LUFS is the level commonly measured |
| `podcasts` | −16 LUFS ±1 | −1 dBTP | [Apple Podcasts audio requirements](https://podcasters.apple.com/support/893-audio-requirements) |
| `ebu` | −23 LUFS ±0.2 (±1.0 where −23 isn't practical, as in live programmes) | −1 dBTP | [EBU R 128](https://tech.ebu.ch/docs/r/r128.pdf) (2023) |

Spotify and YouTube normalize playback, so for them only the true peak can fail a check. Apple Podcasts and EBU R 128 are delivery specs, so the loudness itself has to be within the tolerance.

## How it works

1. **Decoding.** `AVAssetReader` decodes the file to 32-bit float.
2. **K-weighting.** Two biquad filters model how we hear: a high shelf, then a high-pass at about 38 Hz.
   - BS.1770 publishes the coefficients for 48 kHz only.
   - Loud designs them for any sample rate from the analog prototypes that Brecht De Man derived (libebur128 uses the same ones).
   - At 48 kHz they reproduce the published coefficients to within 1e-8.
3. **Energy in 10 ms steps.** Each channel's filtered signal is squared and weighted: the surrounds count 1.41 and the LFE channel is left out. The weighted energy is summed into 10 ms steps, which places every window precisely and keeps memory small (about 3 MB per hour).
4. **Integrated loudness.**
   - Loud measures 400 ms blocks, starting a new one every 100 ms.
   - Blocks below −70 LUFS are dropped. So are blocks more than 10 LU below the loudness of the blocks that are left.
   - The remaining blocks are averaged.
5. **Loudness range.**
   - Loud measures 3 s windows every 100 ms, with 1.5 s of silence after the end, as Tech 3342 asks of file-based meters.
   - It applies gates at −70 LUFS and −20 LU, then takes the 95th percentile minus the 10th.
   - The percentiles are picked the same way as in the EBU's reference implementation.
6. **True peak.**
   - Loud oversamples 4× (2× at 96 kHz and above) with a 49-tap Hann-windowed sinc.
   - Each phase is a 13-tap filter, run with Accelerate's `vDSP_conv`.

## Accuracy

The test suite synthesizes the EBU's minimum-requirements test signals and checks Loud's readings against the published tolerances.

**EBU Tech 3341, loudness:**

| Case | Signal | Expected | Result |
|---|---|---|---|
| 1, 2 | 1 kHz stereo at −23 and −33 dBFS | M, S, I = level ±0.1 | ✓ |
| 3, 4 | Quiet and very quiet tones around a −23 dBFS tone | I = −23.0 ±0.1 (relative and absolute gates) | ✓ |
| 5 | −26, −20 and −26 dBFS | I = −23.0 ±0.1 | ✓ |
| 6 | 5.0 channels at −28, −24 and −30 dBFS | I = −23.0 ±0.1 (channel weights) | ✓ |
| 9, 12 | Alternating tones | Short-term and momentary constant at −23.0 ±0.1 | ✓ |
| 10, 13 | Tones with shifted starts | Max short-term and momentary −23.0 ±0.1 | ✓ |

**EBU Tech 3341, true peak:**

| Case | Signal | Expected | Result |
|---|---|---|---|
| 15–19 | Sines at fs/4, fs/6 and fs/8 whose peaks fall between samples | −6.0 and +3.0 dBTP, +0.2/−0.4 | ✓ |

**EBU Tech 3342, loudness range:**

| Case | Signal | Expected | Result |
|---|---|---|---|
| 1–4 | Two-tone and five-tone sequences | LRA 10, 5, 20 and 15 LU ±1 | ✓ |

**Other checks:**
- The 48 kHz filter coefficients match BS.1770's.
- A full-scale 997 Hz sine in one channel reads −3.01 LUFS.
- 32, 44.1 and 96 kHz give the same results.
- A WAV file and an AAC file decode to the same reading.

**Against ffmpeg.** On five real files (three videos, one spoken AAC and one test tone):

- **Integrated loudness** matched ffmpeg's `ebur128` filter to the tenth of a LU on every file.
- **True peak** was within 0.2 dB.
- **Loudness range** was within 0.4 LU. ffmpeg doesn't add the trailing silence that Tech 3342 describes, which matters most on short clips.

## Build from source

```bash
swift build -c release
sudo cp .build/release/loud /usr/local/bin/
```

Needs macOS 13 or later and Xcode 16 or later. `swift test` runs the 21 tests in about 40 seconds (debug builds are slow at DSP).

## Roadmap

- [x] A Homebrew tap: `brew install monsefknk/tap/loud`
- [ ] `loud fix`: apply the gain, with a true-peak limiter, to reach a target
- [ ] A loudness-over-time graph in the terminal
- [ ] Dialogue-gated loudness, for film and TV deliverables
- [ ] Linux: WAV and FLAC decoding without AVFoundation

## Known limitations

- **macOS only.** Decoding uses AVFoundation, and the filters use Accelerate.
- **Mono is one channel.** A mono file is measured as one channel, as BS.1770 says. Played through two speakers, it sounds about 3 dB louder.
- **The channel layout is inferred from the channel count**, not read from the file. Loud understands mono, stereo, 3.0, quad, 5.0, 5.1 and 7.1.
- **Only a video's first audio track** is measured.
- **YouTube's target is not published.** −14 LUFS is what people measure.
- **Not every EBU test is in the suite.** These need the EBU's own recordings, so they aren't included:
  - The authentic-programme tests: Tech 3341 cases 7 and 8, and Tech 3342 cases 5 and 6.
  - True-peak cases 20 to 23.

  Cases 11 and 14 are for live meters.
- **The release binary isn't notarized.** See [Install](#install) for the one-line fix.

## Contributing

Bug reports and pull requests are welcome; see [CONTRIBUTING.md](CONTRIBUTING.md). If Loud disagrees with another BS.1770 meter on a file, please open an issue with both readings. Include the file too if you can share it.

## License

MIT © Monsef Kounka

# Kolay EQ for Mac

> **Moved:** development continues in [kolay-mac](https://github.com/makolay322/kolay-mac), where the app is called **Kolay EQ** and updates itself. Install it with:
>
> ```sh
> curl -fsSL https://raw.githubusercontent.com/makolay322/kolay-mac/main/install.sh | sh -s -- eq
> ```
>
> The rest of this page describes the earlier standalone version in this repository.

A lightweight macOS menu bar parametric equalizer powered by Core Audio process taps — no virtual audio driver and no external dependencies. (*Kolay* is Turkish for "easy".)

## Requirements

- **macOS 14.4** or later (Core Audio process taps API)
- **Xcode Command Line Tools** (`xcode-select --install`) for building from source
- **Screen & System Audio Recording** permission granted to `Kolay EQ for Mac.app` on first launch

> Do not run Kolay EQ for Mac alongside another system-wide audio equalizer.

## Audio Processing Features

- **Per-device targeting:** Applies EQ **only to the output device you select**; all other audio outputs remain untouched.
- **Equalizer APO / AutoEq parametric profiles:** Imports standard `.txt` parametric EQ files supporting `PK` / `PEQ` (peaking), `LSC` / `LS` (low-shelf), and `HSC` / `HS` (high-shelf) biquad filters (omitted `Q` defaults to `0.707`).
- **Bass boost slider:** Live low-shelf adjustment (`LSC Fc 100 Hz Gain X dB Q 1.000`, `-12` to `+12 dB`) stacked cleanly on top of the active profile.
- **Preamp & anti-clipping:** Manual preamp offset (`-20` to `+20 dB`) layered on top of automatic anti-clipping headroom calculation.
- **Native menu bar app:** English and Turkish UI, optional launch at login (enabled on first run, toggleable in the menu), and zero virtual drivers or third-party runtime dependencies.

## Install

Build and install locally from source:

```bash
git clone https://github.com/makolay322/kolay-eq-for-mac.git
sh kolay-eq-for-mac/build.sh
open ~/Applications/"Kolay EQ for Mac.app"
```

On first launch, allow audio capture when macOS prompts. If you hear no audio, verify **System Settings → Privacy & Security → Screen & System Audio Recording**.

## Usage

1. Click the slider icon in the macOS menu bar and pick your target **Output device**.
2. Open **EQ: None** (or **EQ: \<profile\>**) → **Load parametric EQ…** to import a `.txt` profile.
3. Imported profiles are stored under `~/Library/Application Support/Kolay EQ for Mac/Profiles` (accessible via **Open profile folder**).
4. Adjust bass or preamp using the sliders, or enter exact numbers with **Type bass value…** / **Type preamp value…**.

Sample profiles are included in [`examples/`](examples):

```text
Preamp: -5.6 dB
Filter 1: ON PK Fc 77 Hz Gain 0.4 dB Q 2.000
Filter 2: ON LSC Fc 100 Hz Gain 5.0 dB Q 1.000
```

> **Note:** The sample profiles already include a `+5 dB` bass shelf, so the bass slider adds on top of that (set `-5 dB` to cancel it). Some profiles (especially HD600) apply large boosts — start at a low listening volume.

## Testing

Verify profile parsing and filter math against the bundled sample profiles:

```bash
~/Applications/"Kolay EQ for Mac.app"/Contents/MacOS/KolayEQ --test kolay-eq-for-mac/examples/*.txt
```

## Privacy

Runs entirely offline on your Mac. Audio is processed locally in memory via Core Audio; there is no network usage, telemetry, or analytics.

## Credits

The Core Audio process-tap audio path follows the approach used in [MacEQ](https://github.com/jatinindia/MacEQ). Biquad filter coefficients follow the RBJ Audio EQ Cookbook. Sample profiles target RTINGS headphone measurements; this project is not affiliated with RTINGS.

## License

[MIT](LICENSE)

# Kolay EQ for Mac

A tiny menu bar parametric equalizer for macOS. *Kolay* is Turkish for "easy".
[Türkçe açıklama aşağıda.](#türkçe)

- Applies EQ **only to the output device you pick**; other outputs are left alone
- Loads Equalizer APO / AutoEq parametric `.txt` files
- Bass boost slider (`LSC Fc 100 Hz Gain X dB Q 1.000`, -12 to +12 dB)
- Preamp slider (-20 to +20 dB on top of the automatic anti-clipping preamp)
- Launches at login
- English and Turkish
- No virtual audio driver and no dependencies: it uses Core Audio process taps

## Install

Requires macOS 14.4 or later and the Xcode Command Line Tools (`xcode-select --install`).

```bash
git clone https://github.com/makolay322/kolay-eq-for-mac.git
```

```bash
sh kolay-eq-for-mac/build.sh
```

```bash
open ~/Applications/"Kolay EQ for Mac.app"
```

On first launch, allow audio capture when macOS asks. If you hear nothing, check
System Settings → Privacy & Security → Screen & System Audio Recording.

Launch at login is turned on at first run; you can turn it off in the menu.
Do not run it together with another system-wide equalizer.

## Use

Click the slider icon in the menu bar, choose your **Output device**, then open
**EQ: None** (or **EQ: \<profile\>**) → **Load parametric EQ…**. Loaded profiles are
saved under `~/Library/Application Support/Kolay EQ for Mac/Profiles` (accessible via
**Open profile folder**). You can also enter exact values with **Type bass value…** /
**Type preamp value…**. Sample profiles are in [`examples/`](examples).

Expected file format:

```
Preamp: -5.6 dB
Filter 1: ON PK Fc 77 Hz Gain 0.4 dB Q 2.000
Filter 2: ON LSC Fc 100 Hz Gain 5.0 dB Q 1.000
```

Supported filter types: `PK`/`PEQ`, `LSC`/`LS`, `HSC`/`HS` (omitted `Q` defaults to `0.707`).

The example profiles already contain a +5 dB bass shelf, so the bass slider adds to
that (set it to -5 to cancel it). Some of them use large boosts, the HD600 one in
particular: start at a low volume.

## Test

```bash
~/Applications/"Kolay EQ for Mac.app"/Contents/MacOS/KolayEQ --test kolay-eq-for-mac/examples/*.txt
```

## Türkçe

macOS için küçük bir menü çubuğu parametrik ekolayzırı.

- EQ **yalnızca seçtiğin ses çıkışına** uygulanır
- Parametrik `.txt` EQ dosyası yüklenir
- Bas (100 Hz low shelf) ve preamp kaydırıcıları
- Açılışta kendiliğinden başlar
- Türkçe ve İngilizce (menüden **Dil**)

Kurulum için yukarıdaki üç komutu sırayla çalıştır (macOS 14.4+ ve Xcode Command
Line Tools gerekir). İlk açılışta ses yakalama iznini onayla.

## Credits

The tap-based audio path follows the approach used in
[MacEQ](https://github.com/jatinindia/MacEQ). Filters use the RBJ Audio EQ Cookbook.
The example profiles target RTINGS headphone measurements; this project is not
affiliated with RTINGS.

## License

[MIT](LICENSE)

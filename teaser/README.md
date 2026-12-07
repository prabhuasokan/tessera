# Teaser

A 30-second vertical (9:16) film of the MiniToo, modelled and animated entirely from code in Blender.

```bash
../.build/release/Tessera --status-frames frames "Ship the launch page"   # the real status animations
blender -b -P teaser.py -- eevee 1 720                                      # fast draft; use `cycles` for the final
uv run --with pillow python title.py
./encode.sh
```

`teaser.py` expects the logo frames from `branding/flow.py` and `branding/logo.py` in `../logo/flow-frames` and `../logo/floor-frames` (adjust `LOGO` if you keep them elsewhere).

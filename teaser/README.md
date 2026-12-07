# Teaser

A 20-second film of the MiniToo, modelled and animated entirely from code in Blender.

```bash
../.build/release/Tessera --status-frames frames "Ship the launch page"   # the real status animations
blender -b -P teaser.py -- eevee 1 480                                      # fast draft; use `cycles` for the final
uv run --with pillow python title.py
./encode.sh
```

`teaser.py` expects the logo frames from `branding/flow.py` in `../logo/flow-frames` (adjust `LOGO` if you keep them elsewhere).

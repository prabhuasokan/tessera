#!/bin/zsh
# Turns ./out/f_0001.png … into tessera-teaser.mp4: soft glow on the bright parts, a little grade, the title, fades.
# title.png comes from title.py (uv run --with pillow python title.py).
cd "$(dirname "$0")"
ffmpeg -y -loglevel error -framerate 24 -i out/f_%04d.png -loop 1 -framerate 24 -t 32 -i title.png -filter_complex "
[0]format=gbrp,split=3[a][b][c];
[b]curves=all='0/0 0.55/0 1/1',gblur=sigma=14[g1];
[c]curves=all='0/0 0.35/0 1/0.8',gblur=sigma=46[g2];
[a][g1]blend=all_mode=screen:all_opacity=0.55[x];
[x][g2]blend=all_mode=screen:all_opacity=0.35,eq=contrast=1.10:saturation=1.18:gamma=0.96[v];
[1]format=rgba,fade=t=in:st=28.2:d=0.9:alpha=1[t];
[v][t]overlay=shortest=1,fade=t=in:st=0:d=0.9,fade=t=out:st=31.3:d=0.7,tpad=stop_mode=add:stop_duration=2:color=black,format=yuv420p" \
  -c:v libx264 -crf 15 -preset slow -movflags +faststart tessera-teaser.mp4

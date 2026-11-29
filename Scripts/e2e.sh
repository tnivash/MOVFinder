#!/bin/sh
# Serves a sample page with a short "ad" clip and a long main video on port 8765.
# The main video is only requested after the page's play button is clicked.
set -e
dir=$(mktemp -d)
mkdir "$dir/ad" "$dir/main"
for pair in ad:10 main:90; do
  name=${pair%:*}; seconds=${pair#*:}
  ffmpeg -loglevel error -f lavfi -i "testsrc=size=640x360:rate=15:duration=$seconds" \
    -c:v libx264 -pix_fmt yuv420p -g 30 -f hls -hls_time 5 -hls_playlist_type vod "$dir/$name/index.m3u8"
done
cat > "$dir/page.html" <<'HTML'
<!doctype html><meta charset="utf-8"><title>Sample</title>
<video playsinline src="ad/index.m3u8" width="320"></video>
<button class="play-button">Play</button>
<script>
document.querySelector('.play-button').onclick = function () {
  fetch(['main', 'index.m3u8'].join('/'));
};
</script>
HTML
cat > "$dir/index.html" <<'HTML'
<!doctype html><title>Home</title>
<a href="wrong.html">Big Race Episode 12</a>
<a href="page.html">Big Race Episode 2</a>
<a href="wrong.html">Cooking pasta</a>
HTML
cat > "$dir/searchonly.html" <<'HTML'
<!doctype html><title>Search</title>
<form action="results.html"><input type="search" name="q"></form>
HTML
echo '<!doctype html><a href="page.html">Big Race Episode 2</a>' > "$dir/results.html"
echo '<!doctype html><p>Not this one</p>' > "$dir/wrong.html"
cat > "$dir/two.html" <<'HTML'
<!doctype html><title>Recipes</title>
<a href="wrong.html">Cooking pasta</a>
<a href="page.html">Cooking pasta at home</a>
HTML
exec python3 -m http.server 8765 --bind 127.0.0.1 --directory "$dir"

#!/bin/sh
# motion.render — genera una animación HTML autocontenida a partir de un texto.
# Uso: render.sh "<texto>"
set -eu
text="${1:-}"
if [ -z "$text" ]; then
  echo "motion.render: falta el texto" >&2
  exit 2
fi
slug=$(printf '%s' "$text" | tr '[:upper:]' '[:lower:]' | tr -c 'a-z0-9\n' '-' | tr -s '-' | cut -c1-40 | sed 's/^-*//; s/-*$//')
[ -n "$slug" ] || slug="animacion"
mkdir -p animations
file="animations/$slug.html"
title=$(printf '%s' "$text" | sed 's/&/\&amp;/g; s/</\&lt;/g; s/>/\&gt;/g')
spans=$(printf '%s' "$text" | awk '{ for (i = 1; i <= NF; i++) { w = $i; gsub(/&/, "\\&amp;", w); gsub(/</, "\\&lt;", w); gsub(/>/, "\\&gt;", w); printf "<span>%s</span> ", w } }')
cat > "$file" <<HTML
<!doctype html>
<html lang="es">
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>$title</title>
<style>
  :root { color-scheme: light dark; }
  body { margin: 0; min-height: 100vh; display: grid; place-items: center;
         background: #0d0e11; color: #e6e7ea;
         font: 700 clamp(28px, 7vw, 84px)/1.1 ui-sans-serif, system-ui, -apple-system, "Segoe UI", sans-serif; }
  h1 { margin: 0; padding: 0 6vw; text-align: center; }
  h1 span { display: inline-block; opacity: 0; transform: translateY(.6em) rotate(2deg);
            animation: rise .7s cubic-bezier(.2,.8,.2,1) forwards; }
  h1 span:nth-child(2) { animation-delay: .08s }
  h1 span:nth-child(3) { animation-delay: .16s }
  h1 span:nth-child(4) { animation-delay: .24s }
  h1 span:nth-child(5) { animation-delay: .32s }
  h1 span:nth-child(6) { animation-delay: .40s }
  h1 span:nth-child(7) { animation-delay: .48s }
  h1 span:nth-child(8) { animation-delay: .56s }
  @keyframes rise { to { opacity: 1; transform: none; } }
</style>
<body><h1>$spans</h1></body>
</html>
HTML
printf 'animación creada: %s\n' "$file"

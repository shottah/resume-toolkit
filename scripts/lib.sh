# Shared helpers for scripts/tailor.sh and scripts/scaffold.sh.
# Plain bash (works with macOS bash 3.2); source it, don't run it.

# render_prompt <template-file> NAME=VALUE...
# Print the template with every {{NAME}} replaced by VALUE, copied literally
# (characters such as & \ $ {{ and spaces in VALUE are kept as they are).
# The template is read once from left to right, so values are never re-read.
# Fails if the template uses a {{NAME}} that was not given.
render_prompt() {
  local template="$1"; shift
  local text out="" rest name value pair found
  text="$(cat "$template")" || return 1
  while [[ "$text" == *"{{"* ]]; do
    out="$out${text%%"{{"*}"
    rest="${text#*"{{"}"
    name="${rest%%"}}"*}"
    if [[ "$rest" != *"}}"* || ! "$name" =~ ^[A-Z_]+$ ]]; then
      out="$out{{"            # not a placeholder: keep the braces as text
      text="$rest"
      continue
    fi
    found=""
    for pair in "$@"; do
      if [ "${pair%%=*}" = "$name" ]; then value="${pair#*=}"; found=1; break; fi
    done
    if [ -z "$found" ]; then
      echo "error: unfilled placeholder {{$name}} in $template" >&2
      return 1
    fi
    out="$out$value"
    text="${rest#*"}}"}"
  done
  printf '%s\n' "$out$text"
}

# ensure_source
# On first run, when there is no source/ folder yet, copy the example profile
# from example/source/ so everything works straight away. An existing source/
# is never touched, even if it is empty or missing files.
ensure_source() {
  [ -e source ] && return 0
  local tmp="source.tmp.$$"
  if mkdir "$tmp" 2>/dev/null &&
     cp -R example/source/. "$tmp"/ 2>/dev/null &&
     { [ ! -e source ] || { rm -rf "$tmp"; return 0; }; } &&
     mv "$tmp" source 2>/dev/null; then
    echo "==> Using the example profile — edit source/*.yaml to make it yours." >&2
    return 0
  fi
  rm -rf "$tmp" 2>/dev/null
  echo "error: could not create source/ from example/source/ (is the folder writable?)" >&2
  exit 1
}

# resume_pages
# Print the page length set for resumes: 2 when source/preferences.yaml (or
# .yml) has the line "resume_pages: 2", otherwise 1. Cover letters are always 1.
resume_pages() {
  if grep -qsE '^resume_pages:[[:space:]]*2[[:space:]]*(#.*)?$' source/preferences.yaml source/preferences.yml; then
    echo 2
  else
    echo 1
  fi
}

# page_limit <file.tex>
# Print how many pages a document may have: resume_pages for resume.tex,
# otherwise 1.
page_limit() {
  if [ "$(basename "$1")" = resume.tex ]; then resume_pages; else echo 1; fi
}

# pdf_pages <file.tex>
# Print the page count of the last build, read from tectonic's log in
# <dir>/out/<name>.log (written with --keep-logs). Prints nothing if unknown.
pdf_pages() {
  local log
  log="$(dirname "$1")/out/$(basename "$1" .tex).log"
  [ -f "$log" ] || return 0
  sed -n 's/.*Output written on .* (\([0-9][0-9]*\) pages\{0,1\}.*/\1/p' "$log" | head -1
}

# page_lines <file.tex> <page>
# Print how many lines of text that page of the built PDF has. Needs pdftotext
# (or $PDFTOTEXT); prints nothing when it isn't installed.
page_lines() {
  local pdf tool="${PDFTOTEXT:-pdftotext}"
  pdf="$(dirname "$1")/out/$(basename "$1" .tex).pdf"
  [ -f "$pdf" ] && command -v "$tool" >/dev/null 2>&1 || return 0
  "$tool" -f "$2" -l "$2" -layout "$pdf" - 2>/dev/null | grep -c '[^[:space:]]' || true
}

# fit_gate_warning <notes.md>
# Warn on stderr when the fit score is below 7 (see "Fit gate" in CLAUDE.md).
fit_gate_warning() {
  local fit
  fit="$(sed -n 's/^fit_score: *//p' "$1" | head -1)"
  if [ -n "$fit" ] && ! [[ "$fit" =~ ^[0-9]+$ ]]; then
    echo "==> WARNING: fit_score is not a plain integer ('$fit') — fit gate cannot evaluate it" >&2
  elif [ -n "$fit" ] && [ "$fit" -lt 7 ]; then
    echo "==> WARNING: fit_score=$fit (<7). Gaps: $(sed -n 's/^fit_gaps: *//p' "$1")" >&2
    echo "==> Low-fit application — see CLAUDE.md 'Fit gate' before investing time." >&2
  fi
}

# escape_bare_hash <file.tex>
# Claude sometimes writes "C#" in a letter without the backslash, and a bare #
# in body text stops the LaTeX compile. Escape every # after \begin{document}
# that is not already escaped. The preamble is left alone (macros use #1).
escape_bare_hash() {
  local file="$1" tmp
  tmp="$(mktemp)"
  awk '
    body { out = ""; line = $0
           while ((i = index(line, "#")) > 0) {
             pre = substr(line, 1, i - 1)
             n = 0; j = length(pre)
             while (j > 0 && substr(pre, j, 1) == "\\") { n++; j-- }
             out = out pre (n % 2 ? "#" : "\\#")
             line = substr(line, i + 1)
           }
           print out line; next }
    /\\begin\{document\}/ { body = 1 }
    { print }
  ' "$file" > "$tmp" && cat "$tmp" > "$file"
  rm -f "$tmp"
}

# build_resume <payload.json> <output.tex> <career-ops-dir>
# Turn the JSON payload Claude wrote into a .tex file with career-ops's
# template (build-cv-latex.mjs). $BUILD_CV, when set, is run instead with
# <payload.json> <output.tex>. The fact check is not run here: the builder only
# gets a profile, no cv.md, and scripts/facts.sh reports on the result later.
# Put the summary section in <fragment> above the first \section of <tex>.
# Does nothing when the fragment is empty.
add_summary() {
  local fragment="$1" tex="$2"
  [ -s "$fragment" ] || return 0
  awk -v frag="$fragment" '
    /^\\section\{/ && !done { while ((getline line < frag) > 0) print line; done = 1 }
    { print }
  ' "$tex" > "$tex.tmp" && mv "$tex.tmp" "$tex"
}

# True unless source/preferences.yaml (or .yml) says "resume_summary: false".
resume_summary() {
  ! grep -qsE '^resume_summary:[[:space:]]*(false|no)[[:space:]]*(#.*)?$' source/preferences.yaml source/preferences.yml
}

build_resume() {
  local payload="$1" output="$2" career_ops="$3" node="${NODE:-node}" data rc
  local here; here="$(dirname "${BASH_SOURCE[0]}")"
  if [ -n "${BUILD_CV:-}" ]; then
    "$BUILD_CV" "$payload" "$output" || return
    data="$(mktemp -d "${TMPDIR:-/tmp}/career-ops.XXXXXX")" || return 1
    "${PYTHON:-python3}" "$here/summary.py" "$payload" "$data/payload.json" "$data/summary.tex" \
      && add_summary "$data/summary.tex" "$output"
    rc=$?
    rm -rf "$data"
    return "$rc"
  fi
  command -v "$node" >/dev/null 2>&1 || {
    echo "error: node is not installed (career-ops needs it to build the resume)" >&2; return 1; }
  [ -d "$career_ops/node_modules" ] || {
    echo "error: career-ops has no node_modules" >&2
    echo "       run: npm install --omit=dev --ignore-scripts --prefix $career_ops" >&2
    return 1; }
  data="$(mktemp -d "${TMPDIR:-/tmp}/career-ops.XXXXXX")" || return 1
  "${PYTHON:-python3}" "$(dirname "${BASH_SOURCE[0]}")/career-ops-data.py" source "$data" --profile-only 2>/dev/null || true
  echo "==> building $output from $payload" >&2
  # The template has no summary block, so the summary is taken out of the
  # payload before the build and put back above the first section after it.
  "${PYTHON:-python3}" "$here/summary.py" "$payload" "$data/payload.json" "$data/summary.tex" || {
    echo "error: $payload is not valid JSON" >&2; rm -rf "$data"; return 1; }
  CAREER_OPS_DATA_DIR="$data" "$node" "$career_ops/build-cv-latex.mjs" "$data/payload.json" "$output" >"$data/report" 2>&1
  rc=$?
  [ "$rc" -eq 0 ] || { echo "error: career-ops could not build the resume:" >&2; tail -20 "$data/report" >&2; }
  [ "$rc" -eq 0 ] && { add_summary "$data/summary.tex" "$output"; rc=$?; }
  rm -rf "$data"
  [ "$rc" -eq 0 ] || return "$rc"
  # Two small changes to what the template produces, made here because
  # vendor/career-ops is never edited:
  #  - it carries two pdfLaTeX-only lines that stop tectonic (XeTeX);
  #    career-ops's own generate-latex.mjs strips them the same way;
  #  - a role or project heading could be left alone at the foot of a page,
  #    so each heading now asks for room for itself and its first bullet.
  awk '
    /\\pdfgentounicode[[:space:]]*=/ || /\\input\{glyphtounicode\}/ { next }
    /^\\begin\{document\}/ && !done {
      print "% resume-toolkit: keep each heading with its first bullet."
      print "\\usepackage{needspace}"
      print "\\let\\rtkSubheading\\resumeSubheading"
      print "\\renewcommand{\\resumeSubheading}{\\needspace{5\\baselineskip}\\rtkSubheading}"
      print "\\let\\rtkProjectHeading\\resumeProjectHeading"
      print "\\renewcommand{\\resumeProjectHeading}{\\needspace{4\\baselineskip}\\rtkProjectHeading}"
      done = 1
    }
    { print }
  ' "$output" > "$output.tmp" && mv "$output.tmp" "$output"
}

# career_ops_dir
# Print where career-ops is checked out ($CAREER_OPS_DIR, or vendor/career-ops).
# Fails with a hint when its evaluation mode is not there.
career_ops_dir() {
  local dir="${CAREER_OPS_DIR:-vendor/career-ops}"
  if [ ! -f "$dir/modes/oferta.md" ] || [ ! -f "$dir/modes/_shared.md" ]; then
    echo "error: career-ops is not checked out ($dir/modes/oferta.md is missing)" >&2
    echo "       run: git submodule update --init" >&2
    return 1
  fi
  printf '%s\n' "$dir"
}

# fit_from_career_ops <score>
# Print the 1-10 fit_score for a career-ops global score (1.0-5.0): the score
# doubled and rounded, so 3.5 is 7 and 4.2 is 8. Fails on anything else.
fit_from_career_ops() {
  printf '%s\n' "$1" | awk '
    /^[1-5](\.[0-9])?$/ && $1 <= 5 { n = int($1 * 2 + 0.5); if (n < 1) n = 1; print n; ok = 1 }
    END { exit ok ? 0 : 1 }'
}

# sync_fit_score <notes.md>
# When the frontmatter has a career_ops_score, rewrite fit_score from it.
# Notes without one (older applications, or written by hand) are left alone.
sync_fit_score() {
  local notes="$1" score fit tmp
  score="$(sed -n 's/^career_ops_score: *\([0-9.]*\) *$/\1/p' "$notes" | head -1)"
  [ -n "$score" ] || return 0
  fit="$(fit_from_career_ops "$score")" || {
    echo "==> WARNING: career_ops_score is not a score from 1.0 to 5.0 ('$score')" >&2; return 0; }
  tmp="${notes}.tmp.$$"
  F="$fit" awk '
    NR == 1 && $0 == "---"  { fm = 1; print; next }
    fm && $0 == "---"       { fm = 0; print; next }
    fm && /^fit_score:/     { print "fit_score: " ENVIRON["F"]; next }
                            { print }' "$notes" > "$tmp" && mv "$tmp" "$notes"
}

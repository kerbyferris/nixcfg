#!/usr/bin/env bash
# pdf-to-epub.sh — turn a prose PDF book into a reflowable EPUB for CrossPoint Reader
# (Seeed reTerminal Sticky, 3.97" 800x480 e-ink).
#
# Pipeline: docling (PDF -> Markdown + referenced images) -> ImageMagick (downscale,
# greyscale) -> pandoc (Markdown -> EPUB 3, TOC from headings, cover from page 1).
#
# CrossPoint has no PDF engine by design (SCOPE.md: fixed-layout panning is a poor
# e-ink experience), so anything that should end up in Readwise as a highlight has
# to be text — i.e. EPUB. Quality of the extraction IS quality of the highlights.
#
# Run by path; nothing is installed by nix. First run pulls the tool closures from
# nixpkgs and docling's models (~500 MB) into ~/.cache/docling.
#
#   bin/pdf-to-epub.sh book.pdf
#   bin/pdf-to-epub.sh --ocr --title "Real Title" --author "A. Author" book.pdf
#   bin/pdf-to-epub.sh --out-dir ~/books *.pdf

set -euo pipefail

SELF="$(readlink -f "${BASH_SOURCE[0]}")"
PROG="${SELF##*/}"

# Panel is 800 px wide. Bigger images cost page-turn time on the device (CrossPoint
# warns that a ~2000 px cover takes ~10 s to convert for the sleep screen).
MAX_IMG_PX=800
COVER_PX=600
LANG_CODE=en
OCR_LANG=eng
TABLES=0

THREADS="$(nproc --ignore=2 2>/dev/null || nproc)"
[[ ${THREADS:-0} -ge 1 ]] || THREADS=1

die() { printf '%s: %s\n' "$PROG" "$*" >&2; exit 1; }
say() { printf '%s\n' "$*" >&2; }

usage() {
	cat <<EOF
$PROG — convert prose PDFs into reflowable EPUBs for CrossPoint Reader

Usage: $PROG [options] FILE.pdf [FILE.pdf ...]

Options:
  -o, --out FILE        Output EPUB path (single input only)
      --out-dir DIR     Directory for outputs (default: next to each PDF)
      --title TEXT      Override title (default: PDF metadata, else filename)
      --author TEXT     Override author (default: PDF metadata)
      --lang CODE       EPUB language tag (default: $LANG_CODE)
      --max-image-px N  Shrink embedded images to this box (default: $MAX_IMG_PX)
      --no-cover        Do not render page 1 as the cover image
      --keep-color      Keep images in colour (default: greyscale, for e-ink)

Scans / odd sources:
      --ocr             Run OCR first (ocrmypdf + tesseract, $OCR_LANG);
                        use when the PDF has no text layer
      --ocr-lang LIST   tesseract languages (default: $OCR_LANG; nixpkgs'
                        tessdata ships eng only)
      --spread          Split two-page spreads (mutool poster -x 2) before anything
      --tables          Enable docling's table-structure model (slower; off by
                        default because prose books rarely need it)

Debug:
      --keep-md DIR     Keep the intermediate Markdown + images in DIR
  -h, --help           This message

The 'nix shell' wrapper runs with --impure and NIXPKGS_ALLOW_UNFREE=1 because
docling depends on the unfree python-saxonche. Set PDF2EPUB_TOOLCHAIN=1 to skip
the wrapper when the tools are already on PATH, or PDF2EPUB_NIXPKGS to a flake
ref (e.g. 'path:/home/kerby/nixcfg') to pin the toolchain.

What it does per file: pdfinfo (metadata/pages) -> [spread split] -> [OCR] ->
docling standard pipeline -> greyscale + downscale images -> pandoc EPUB 3 with
--toc/--split-level=1 so chapters stay small on the device.

Exit codes: 0 ok, 1 failure, 2 usage.
EOF
}

ORIG_ARGS=("$@")

DECLARE_INPUTS=()
OUT_FILE=""
OUT_DIR=""
TITLE_OVERRIDE=""
AUTHOR_OVERRIDE=""
DO_OCR=0
DO_SPREAD=0
KEEP_MD=""
KEEP_COLOR=0
WANT_COVER=1

while (($#)); do
	case "$1" in
	-h | --help)
		usage
		exit 0
		;;
	-o | --out)
		[[ $# -ge 2 ]] || die "option $1 needs a value"
		OUT_FILE="$2"
		shift 2
		;;
	--out-dir)
		[[ $# -ge 2 ]] || die "option $1 needs a value"
		OUT_DIR="$2"
		shift 2
		;;
	--title)
		[[ $# -ge 2 ]] || die "option $1 needs a value"
		TITLE_OVERRIDE="$2"
		shift 2
		;;
	--author)
		[[ $# -ge 2 ]] || die "option $1 needs a value"
		AUTHOR_OVERRIDE="$2"
		shift 2
		;;
	--lang)
		[[ $# -ge 2 ]] || die "option $1 needs a value"
		LANG_CODE="$2"
		shift 2
		;;
	--max-image-px)
		[[ $# -ge 2 ]] || die "option $1 needs a value"
		MAX_IMG_PX="$2"
		shift 2
		;;
	--ocr-lang)
		[[ $# -ge 2 ]] || die "option $1 needs a value"
		OCR_LANG="$2"
		shift 2
		;;
	--keep-md)
		[[ $# -ge 2 ]] || die "option $1 needs a value"
		KEEP_MD="$2"
		shift 2
		;;
	--ocr) DO_OCR=1; shift ;;
	--spread) DO_SPREAD=1; shift ;;
	--tables) TABLES=1; shift ;;
	--no-cover) WANT_COVER=0; shift ;;
	--keep-color) KEEP_COLOR=1; shift ;;
	--)
		shift
		break
		;;
	-*)
		die "unknown option: $1 (try --help)"
		;;
	*)
		break
		;;
	esac
done

DECLARE_INPUTS=("$@")
((${#DECLARE_INPUTS[@]})) || {
	usage >&2
	exit 2
}
if [[ -n $OUT_FILE && ${#DECLARE_INPUTS[@]} -gt 1 ]]; then
	die "--out takes a single input; use --out-dir for several"
fi

# ---------------------------------------------------------------- toolchain ----
# Everything comes from nixpkgs so this works on a clean machine. The guard var
# stops a re-exec loop if a package is broken.
if [[ "${PDF2EPUB_TOOLCHAIN:-}" != 1 ]]; then
	# docling depends on python-saxonche, which nixpkgs marks unfree, so the ref
	# has to be instantiated impurely with the allowance set or nix refuses it.
	repo="${PDF2EPUB_NIXPKGS:-nixpkgs}"
	pkgs=("$repo#docling" "$repo#pandoc" "$repo#poppler-utils" "$repo#imagemagick")
	((DO_OCR)) && pkgs+=("$repo#ocrmypdf" "$repo#tesseract")
	((DO_SPREAD)) && pkgs+=("$repo#mupdf")
	export PDF2EPUB_TOOLCHAIN=1 NIXPKGS_ALLOW_UNFREE=1
	exec nix shell --impure "${pkgs[@]}" --command "$SELF" "${ORIG_ARGS[@]}"
fi

for t in docling pandoc pdfinfo pdftoppm magick; do
	command -v "$t" >/dev/null || die "missing tool: $t (run without PDF2EPUB_TOOLCHAIN=1)"
done

WORK="$(mktemp -d "${TMPDIR:-/tmp}/pdf2epub.XXXXXX")"
cleanup() { [[ -n ${WORK:-} && -d $WORK ]] && rm -rf "$WORK"; }
trap cleanup EXIT

# ------------------------------------------------------------------ helpers ----
# PDF metadata is frequently machine junk ("Microsoft Word - draft.doc"), which
# would end up as the book title on the device and in Readwise.
clean_field() {
	local s="$1"
	s="${s#"${s%%[![:space:]]*}"}" # ltrim
	s="${s%"${s##*[![:space:]]}"}" # rtrim
	s="$(printf '%s' "$s" | tr '\t\r\n' '   ')"
	s="$(printf '%s' "$s" | sed -E \
		-e 's/^(Microsoft (Word|PowerPoint|Publisher)|LibreOffice|OpenOffice)[[:space:]]*-[[:space:]]*//I' \
		-e 's/\.(docx?|rtf|odt|indd|qxd|qxp|tex|pdf|txt|html?)$//I' \
		-e 's/[[:space:]]+/ /g')"
	s="${s%"${s##*[![:space:]]}"}"
	printf '%s' "$s"
}

pretty_stem() {
	local s="${1##*/}"
	s="${s%.*}"
	s="${s//_/ }"
	# Drop ebook-site tags and "(1)"-style counters; leave real hyphens alone
	# (de-hyphenating turned "book-sample" into "book - sample").
	s="$(printf '%s' "$s" | sed -E \
		-e 's/[[:space:]]*\((z-?lib[^)]*|1lib[^)]*|libgen[^)]*|annas-archive[^)]*)\)//Ig' \
		-e 's/[[:space:]]*\([0-9]+\)$//' \
		-e 's/[[:space:]]+/ /g')"
	clean_field "$s"
}

# 'Title' from pdfinfo, or "" — pdfinfo prints 'Title:' with an empty value a lot.
pdf_field() {
	sed -nE "s/^$1:[[:space:]]*(.*)$/\1/p" "$2" | head -n 1
}

# ------------------------------------------------------------------ convert ----
convert_one() {
	local pdf="$1" out="$2"
	local base md_dir md_file pages title author src

	[[ -f $pdf ]] || die "no such file: $pdf"
	[[ -r $pdf ]] || die "not readable: $pdf"

	say ""
	say "=== $(basename "$pdf")"

	local info="$WORK/info.txt"
	if ! pdfinfo "$pdf" >"$info" 2>"$WORK/pdfinfo.err"; then
		local err
		err="$(tr '\n' ' ' <"$WORK/pdfinfo.err")"
		case "$err" in
		*assword* | *ncrypt*) die "encrypted PDF — decrypt it first: $err" ;;
		*) die "cannot read PDF: $err" ;;
		esac
	fi
	pages="$(pdf_field Pages "$info")"
	pages="${pages:-0}"

	base="$(basename "$pdf")"
	base="${base%.*}"
	base="$(printf '%s' "$base" | tr -c 'A-Za-z0-9._-' '_')"

	title="${TITLE_OVERRIDE:-$(clean_field "$(pdf_field Title "$info")")}"
	case "${title,,}" in
	"" | untitled | "no title" | "unknown" | book1 | document | microsoft\ word\ -\ *)
		title="$(pretty_stem "$pdf")"
		;;
	esac
	title="${TITLE_OVERRIDE:-$title}"

	author="${AUTHOR_OVERRIDE:-$(clean_field "$(pdf_field Author "$info")")}"
	case "${author,,}" in
	"" | unknown | "unknown author" | admin | administrator | user | owner | author | microsoft\ office\ user)
		author=""
		;;
	esac
	author="${AUTHOR_OVERRIDE:-$author}"

	say "  pages: $pages   title: $title${author:+   author: $author}"

	# Stage under a known name so downstream output paths are deterministic
	# regardless of the input's characters.
	src="$WORK/$base.pdf"
	cp -- "$pdf" "$src"

	if ((DO_SPREAD)); then
		say "  splitting two-page spreads (mutool poster -x 2)"
		mutool poster -x 2 "$src" "$WORK/split.pdf" ||
			die "mutool poster failed (spread left un-split)"
		mv -f "$WORK/split.pdf" "$src"
	fi

	if ((DO_OCR)); then
		say "  OCR (ocrmypdf, $OCR_LANG) — pages that already have text are skipped"
		ocrmypdf --skip-text --deskew --clean --rotate-pages --optimize 1 \
			-l "$OCR_LANG" "$src" "$WORK/ocr.pdf" ||
			die "ocrmypdf failed (needs tesseract data for '$OCR_LANG')"
		mv -f "$WORK/ocr.pdf" "$src"
	else
		# A text-less scan converts to an empty book; catch it cheaply. `cut` reads
		# to EOF on purpose — `head -c` closes the pipe early, and with pipefail the
		# resulting SIGPIPE made every text PDF look like a scan.
		local probe=""
		if ((pages > 0)); then
			probe="$(pdftotext -f 1 -l $((pages > 12 ? 12 : pages)) "$src" - 2>/dev/null |
				tr -d '[:space:]' | cut -c1-400)" || true
		fi
		if [[ -z $probe ]]; then
			say "  ! no text layer found in the first pages — this looks like a scan."
			say "    Re-run with --ocr, or the EPUB will be empty."
		fi
	fi

	md_dir="$WORK/md"
	mkdir -p "$md_dir"
	say "  docling standard pipeline ($THREADS threads) — models load on first run, be patient"
	local -a dargs=(
		convert "$src"
		--to md
		--output "$md_dir"
		--image-export-mode referenced
		--heading-hierarchy
		--num-threads "$THREADS"
	)
	((TABLES)) || dargs+=(--no-tables)
	((DO_OCR)) || dargs+=(--no-ocr)
	docling "${dargs[@]}" >&2 || die "docling conversion failed"

	md_file="$(find "$md_dir" -maxdepth 1 -type f -name '*.md' | head -n 1)"
	[[ -n $md_file ]] || die "docling produced no Markdown"
	[[ -s $md_file ]] || die "docling produced empty Markdown (no text layer? try --ocr)"

	# ---- sanity: is this actually text, and does it have a usable structure?
	local words headings
	words="$(wc -w <"$md_file" | tr -d ' ')"
	headings="$(grep -cE '^#{1,6} ' "$md_file" || true)"
	say "  extracted: $words words, $headings heading(s)"
	if ((pages > 10 && words / pages < 40)); then
		say "  ! only $((words / pages)) words per page — the text layer is probably broken."
		say "    For a scan, re-run with --ocr; otherwise check the PDF's fonts."
	fi

	# docling's inferred levels are relative, not absolute: on a mid-chapter sample
	# the chapter title came out as h2 and the subsections as h4, so pandoc's
	# --split-level=1 split nothing and the whole book became one XHTML file.
	# Shifting the shallowest heading to h1 makes "chapter" mean the same thing for
	# every book.
	local minlvl lvl_shift h1n h2n
	if ((headings > 0)); then
		minlvl="$(grep -oE '^#+' "$md_file" | awk '{ print length($0) }' | sort -n | head -1)"
		lvl_shift=$((minlvl - 1))
		if ((lvl_shift > 0)); then
			awk -v s="$lvl_shift" '
				/^#{1,6} / {
					match($0, /^#+/); lvl = RLENGTH - s; if (lvl < 1) lvl = 1
					h = ""; for (i = 0; i < lvl; i++) h = h "#"
					print h substr($0, RLENGTH + 1)
					next
				}
				{ print }
			' "$md_file" >"$md_file.new" && mv -f "$md_file.new" "$md_file"
			say "  normalised heading levels (shallowest h$minlvl -> h1)"
		fi
	fi
	h1n="$(grep -cE '^# ' "$md_file" || true)"
	h2n="$(grep -cE '^## ' "$md_file" || true)"

	if ((h1n == 0)); then
		say "  ! no chapter-level heading found — adding one so the TOC is not empty"
		say "    (chapter navigation will be coarse: 1 chapter)"
		{
			printf '# %s\n\n' "$title"
			cat "$md_file"
		} >"$md_file.new"
		mv -f "$md_file.new" "$md_file"
		h1n=1
	fi

	# One h1 plus real h2s means the h1 is a book title, not a chapter boundary.
	local split_lvl=1
	if ((h1n <= 1 && h2n >= 2)); then
		split_lvl=2
		say "  splitting at level 2 ($h1n h1, $h2n h2)"
	fi

	# ---- images: an e-ink panel is greyscale and 800 px wide
	local imgs=0
	local -a imgs_all=()
	mapfile -d '' imgs_all < <(
		find "$md_dir" -type f \( -iname '*.png' -o -iname '*.jpg' -o -iname '*.jpeg' \) -print0
	)
	if ((${#imgs_all[@]})); then
		imgs=${#imgs_all[@]}
		local color_arg=(-colorspace Gray)
		((KEEP_COLOR)) && color_arg=()
		printf '%s\0' "${imgs_all[@]}" |
			xargs -0 -r magick mogrify -strip "${color_arg[@]}" -resize "${MAX_IMG_PX}x${MAX_IMG_PX}>" ||
			die "ImageMagick resize failed"
	fi

	# ---- cover: page 1, shrunk (CrossPoint converts it for the sleep screen)
	local cover=""
	if ((WANT_COVER)) && ((pages > 0)); then
		if pdftoppm -f 1 -l 1 -r 100 -png -singlefile "$src" "$WORK/cover" 2>/dev/null &&
			[[ -f "$WORK/cover.png" ]]; then
			local cov_arg=(-colorspace Gray)
			((KEEP_COLOR)) && cov_arg=()
			magick "$WORK/cover.png" "${cov_arg[@]}" -resize "${COVER_PX}x>" -strip "$WORK/cover-sm.png" &&
				cover="$WORK/cover-sm.png"
		fi
	fi

	# ---- EPUB
	mkdir -p "$(dirname "$out")"
	local out_abs md_abs
	out_abs="$(realpath -m "$out")"
	md_abs="$(realpath -m "$md_file")"
	local -a pargs=(
		"$md_abs" -o "$out_abs"
		-f markdown -t epub3
		--toc --toc-depth=2 "--split-level=$split_lvl" --epub-title-page=false
		--metadata "title=$title"
		--metadata "lang=$LANG_CODE"
	)
	[[ -n $author ]] && pargs+=(--metadata "author=$author")
	[[ -n $cover ]] && pargs+=(--epub-cover-image "$cover")
	pandoc "${pargs[@]}" || die "pandoc failed"

	[[ -s $out_abs ]] || die "pandoc wrote an empty EPUB"

	if [[ -n $KEEP_MD ]]; then
		mkdir -p "$KEEP_MD"
		cp -a "$md_file" "$KEEP_MD/"
		[[ -d "$md_dir/${base}_artifacts" ]] && cp -a "$md_dir/${base}_artifacts" "$KEEP_MD/"
		say "  kept Markdown + images in $KEEP_MD"
	fi

	say "  -> $out_abs ($(du -h "$out_abs" | cut -f1), $h1n chapter(s), $imgs image(s))"
}

# --------------------------------------------------------------------- main ----
for pdf in "${DECLARE_INPUTS[@]}"; do
	if [[ -n $OUT_FILE ]]; then
		out="$OUT_FILE"
	elif [[ -n $OUT_DIR ]]; then
		out="$OUT_DIR/$(basename "${pdf%.*}").epub"
	else
		out="${pdf%.*}.epub"
	fi
	convert_one "$pdf" "$out"
done

say ""
say "Done. Copy the EPUB anywhere on the SD card (the browser covers the whole card),"
say "then open it on the device. If rendering misbehaves, use the built-in EPUB Optimizer."

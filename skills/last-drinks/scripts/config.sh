# config.sh: settings and paths, shared by last-drinks.sh and the plugin's hooks. Sourced, never run.
#
# Settings live in a markdown file, ~/.last-drinks/config.md (LAST_DRINKS_HOME moves the folder).
# It is read as text with awk. Nothing in it is sourced or run, except a repo's "before landing"
# command, which last-drinks.sh runs when that repo lands. README.md, "Settings", has the format.

LD_HOME="${LAST_DRINKS_HOME:-$HOME/.last-drinks}"
LD_CONFIG="$LD_HOME/config.md"

case "$(uname -s 2>/dev/null)" in
  MINGW*|MSYS*|CYGWIN*) IS_WIN=1 ;;
  *) IS_WIN=0 ;;
esac

# cfg_raw <section> <repo or ""> <key>: the first matching "- key: value" line's value.
# Sections are "## " headings (matched in lower case), repos are "### " headings under
# "## Repos". Keys match in lower case, with runs of spaces as one. A value wrapped in
# backticks loses them. Lines inside ``` fences are skipped.
cfg_raw() {
  [ -f "$LD_CONFIG" ] || return 0
  awk -v want_sec="$1" -v want_sub="$2" -v want_key="$3" '
    function trim(s) { sub(/^[ \t]+/, "", s); sub(/[ \t\r]+$/, "", s); return s }
    /^```/ { fence = !fence; next }
    fence { next }
    /^## / { sec = tolower(trim(substr($0, 4))); grp = ""; next }
    /^### / { grp = trim(substr($0, 5)); next }
    /^#/ { next }
    {
      line = $0
      sub(/^[ \t]*[-*][ \t]+/, "", line)
      i = index(line, ":")
      if (i < 2) next
      k = tolower(trim(substr(line, 1, i - 1)))
      gsub(/[ \t]+/, " ", k)
      if (sec != want_sec || grp != want_sub || k != want_key) next
      v = trim(substr(line, i + 1))
      if (length(v) >= 2 && substr(v, 1, 1) == "`" && substr(v, length(v), 1) == "`") v = substr(v, 2, length(v) - 2)
      print v
      exit
    }' "$LD_CONFIG"
}
cfg() { cfg_raw settings "" "$1"; }                 # cfg <key>
cfg_repo() { cfg_raw repos "$1" "$2"; }             # cfg_repo <repo folder name> <key>
lower() { printf '%s' "$1" | tr '[:upper:]' '[:lower:]'; }

expand_home() {
  case "$1" in
    "~") printf '%s' "$HOME" ;;
    "~/"*) printf '%s/%s' "$HOME" "${1#\~/}" ;;
    *) printf '%s' "$1" ;;
  esac
}

# canon <path>: one spelling of a path. An existing folder is resolved through links (pwd -P).
# On Windows the result is C:/x/y, which both bash and git accept, even with a space or an
# apostrophe in it.
canon() {
  local p="$1" d
  [ -n "$p" ] || return 0
  p=$(printf '%s' "$p" | tr '\\' '/')
  if [ -d "$p" ]; then d=$(cd "$p" 2>/dev/null && pwd -P) && p="$d"; fi
  if [ "$IS_WIN" = 1 ] && command -v cygpath >/dev/null 2>&1; then p=$(cygpath -m "$p"); fi
  while [ "${#p}" -gt 1 ] && [ "${p%/}" != "$p" ]; do
    case "$p" in ?:/) break ;; esac
    p="${p%/}"
  done
  printf '%s' "$p"
}
# norm <path>: canon, compared case-blind on Windows, whose file names are.
norm() {
  if [ "$IS_WIN" = 1 ]; then lower "$(canon "$1")"; else canon "$1"; fi
}
# cfg_path <key>: a setting that names a folder, with ~ expanded, canonical. Empty when unset.
cfg_path() {
  local v
  v=$(cfg "$1")
  [ -n "$v" ] || return 0
  canon "$(expand_home "$v")"
}
# json_string <json> <key>: the first "key": "string" value in a hook's input, unescaped. Empty
# when absent. A key inside another string can't match, because JSON escapes that string's quotes.
# A \u escape is left as it is, so a path holding one matches nothing and the hook allows it.
json_string() {
  printf '%s' "$1" | grep -o -E "\"$2\"[[:space:]]*:[[:space:]]*\"([^\"\\\\]|\\\\.)*\"" | head -n 1 |
    sed -E 's/^"[^"]*"[[:space:]]*:[[:space:]]*"//; s/"$//' |
    awk '{
      out = ""; n = length($0)
      for (i = 1; i <= n; i++) {
        c = substr($0, i, 1)
        if (c == "\\" && i < n) {
          i++; c = substr($0, i, 1)
          if (c == "n") c = "\n"; else if (c == "t") c = "\t"; else if (c == "u") c = "\\u"
        }
        out = out c
      }
      printf "%s", out
    }'
}
# ideas_file: where a close's ideas and lessons go. The ideas setting, or ideas.md beside the
# settings file. Point the setting at a Burn My Usage wishlist and its runs pick them up. A
# relative setting is read from the settings folder, never from wherever the session is.
ideas_file() {
  local v
  v=$(cfg ideas)
  [ -n "$v" ] || { canon "$LD_HOME/ideas.md"; return; }
  v=$(expand_home "$v")
  case "$v" in /*|[A-Za-z]:[/\\]*) ;; *) v="$LD_HOME/$v" ;; esac
  canon "$v"
}
# ideas_waiting: how many unticked ideas from closes the ideas file holds.
ideas_waiting() {
  local f n
  f=$(ideas_file)
  [ -f "$f" ] || { printf 0; return 0; }
  n=$(grep -c -E '^- \[ \] .*from a close on [0-9]{4}-[0-9]{2}-[0-9]{2}\)$' "$f" 2>/dev/null)
  printf '%s' "${n:-0}"
}
# inside <path> <folder>: true when path is the folder or below it.
inside() {
  local p f
  p=$(norm "$1"); f=$(norm "$2")
  [ -n "$f" ] || return 1
  case "$p/" in "$f"/*) return 0 ;; esac
  return 1
}

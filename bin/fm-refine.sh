#!/usr/bin/env bash
# fm-refine.sh - land an owner's refine in this home's own private add-on.
#
# WHY. When the owner says "Refine: <what>", the first mate makes that change
# on the owner's own layer at once (.agents/skills/refine/SKILL.md owns when
# and where). A change to how Starship behaves for this home goes into the
# home's private add-on (bin/fm-addon.sh), which an update fast-forwards and
# never overwrites. This script owns the guards around that one write, so the
# first mate edits the add-on only when all of these hold:
#   - the home names a usable add-on;
#   - the add-on is the owner's own: an add-on on github.com must belong to the
#     signed-in GitHub account and be private, because an add-on that belongs to
#     someone else, such as a team's, reaches everyone who uses it, and a public
#     one publishes the change. An origin that is not on github.com was named by
#     hand in config/addon and counts as the owner's own;
#   - the add-on is on its default branch, clean before the edit, and not
#     diverged from its origin. ready first brings a clean add-on that is behind
#     its origin up to it by fast-forward, never by merge, reset or stash.
# The refine then lands as one commit on the add-on's default branch, the home's
# add-on skills are relinked (bin/fm-opt-in-skills.sh) so a new skill is in place
# for the next session, and the commit is pushed to the add-on's own origin, so
# the next update finds the add-on current and fast-forwards over it. A push
# that fails keeps the commit on this machine and says so; the next land sends
# it along with its own.
#
# Usage:
#   fm-refine.sh ready            before the edit: confirm the add-on can take a
#                                 refine. Prints "refine: ready: <checkout>" and
#                                 exits 0, or prints "refine: not here: <reason>"
#                                 and exits 1 when a refine cannot land in this
#                                 home's add-on.
#   fm-refine.sh land <summary>   after the edit: commit every change in the
#                                 add-on as "refine: <summary>", relink the
#                                 add-on's skills and push the commit to the
#                                 add-on's origin. Prints "refine: landed <commit>:
#                                 <summary>", then "refine: saved to the add-on's
#                                 origin" or "refine: kept on this machine only:
#                                 <reason>", and exits 0 once the commit exists.
#                                 Exits 1 on a "refine: not here:" or
#                                 "refine: nothing to land:" line, with no commit.
# <summary> is one line of plain words. Exits 2 on misuse.
#
# Environment overrides, for tests and unusual layouts:
#   FM_HOME, FM_ROOT_OVERRIDE, FM_CONFIG_OVERRIDE
set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FM_ROOT="${FM_ROOT_OVERRIDE:-$(cd "$SCRIPT_DIR/.." && pwd)}"
FM_HOME="${FM_HOME:-${FM_ROOT_OVERRIDE:-$FM_ROOT}}"
export FM_HOME

usage() {  # [exit-status]
  sed -n '/^# Usage:/,/^# <summary> is one line/p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2
  exit "${1:-2}"
}

not_here() {
  printf 'refine: not here: %s\n' "$*"
  exit 1
}

# github_slug <url>: the owner/repo a github.com URL names, lower-cased; fails
# for any other URL.
github_slug() {
  local url
  url=$(printf '%s' "${1%/}" | tr '[:upper:]' '[:lower:]')
  url=${url%.git}
  case "$url" in
    https://github.com/*) url=${url#https://github.com/} ;;
    ssh://git@github.com/*) url=${url#ssh://git@github.com/} ;;
    git@github.com:*) url=${url#git@github.com:} ;;
    *) return 1 ;;
  esac
  [[ $url =~ ^[a-z0-9._-]+/[a-z0-9._-]+$ ]] || return 1
  printf '%s\n' "$url"
}

# default_branch: the add-on's default branch, from origin's HEAD when known.
default_branch() {
  local ref branch
  ref=$(git -C "$ADDON" symbolic-ref --quiet --short refs/remotes/origin/HEAD 2>/dev/null || true)
  if [ -n "$ref" ]; then
    printf '%s\n' "${ref#origin/}"
    return 0
  fi
  for branch in main master; do
    if git -C "$ADDON" show-ref --verify --quiet "refs/heads/$branch"; then
      printf '%s\n' "$branch"
      return 0
    fi
  done
  return 1
}

# check_addon: set ADDON, ORIGIN and BRANCH, or exit on a "not here" line when
# a refine cannot land in this home's add-on.
ADDON=
ORIGIN=
BRANCH=
check_addon() {
  local out status=0 slug login visibility current
  out=$("$SCRIPT_DIR/fm-addon.sh" root 2>&1) || status=$?
  case "$status" in
    0) ADDON=$out ;;
    1) not_here "this home has no add-on (docs/fork-configuration.md \"Private add-on\")" ;;
    *) not_here "${out#fm-addon: }" ;;
  esac
  git -C "$ADDON" rev-parse --is-inside-work-tree >/dev/null 2>&1 \
    || not_here "the add-on at $ADDON is not a git repository"

  ORIGIN=$(git -C "$ADDON" config --get remote.origin.url 2>/dev/null || true)
  if [ -n "$ORIGIN" ] && slug=$(github_slug "$ORIGIN"); then
    if ! login=$(gh api user --jq .login </dev/null 2>/dev/null) || [ -z "$login" ]; then
      not_here "GitHub cannot confirm that the add-on github.com/$slug is your own; sign in with gh auth login"
    fi
    login=$(printf '%s' "$login" | tr '[:upper:]' '[:lower:]')
    if [ "${slug%%/*}" != "$login" ]; then
      not_here "the add-on github.com/$slug belongs to ${slug%%/*}, not to your GitHub account $login, so a change there would reach everyone who uses it"
    fi
    if ! visibility=$(gh repo view "$slug" --json visibility --jq .visibility </dev/null 2>/dev/null); then
      not_here "GitHub cannot say whether the add-on github.com/$slug is private"
    fi
    [ "$visibility" = PRIVATE ] \
      || not_here "the add-on github.com/$slug is not private, so a change there would be public"
  fi

  BRANCH=$(default_branch) || not_here "cannot tell the add-on's default branch"
  current=$(git -C "$ADDON" symbolic-ref --quiet --short HEAD 2>/dev/null || true)
  [ "$current" = "$BRANCH" ] \
    || not_here "the add-on is on ${current:-a detached commit}, not its default branch $BRANCH"
}

# first_change: the first changed path in the add-on, or nothing when clean.
first_change() {
  git -C "$ADDON" status --porcelain --untracked-files=all 2>/dev/null | sed -n '1s/^...//p'
}

cmd_ready() {
  local changed base
  check_addon
  changed=$(first_change)
  [ -z "$changed" ] \
    || not_here "the add-on already has changes not saved yet, starting with $changed; land or look at them first"
  if [ -n "$ORIGIN" ]; then
    if ! git -C "$ADDON" fetch --quiet origin 2>/dev/null; then
      printf 'refine: ready: %s\n' "$ADDON"
      printf "refine: note: the add-on's origin cannot be reached now, so the refine stays on this machine until a later land sends it\n"
      return 0
    fi
    base="refs/remotes/origin/$BRANCH"
    if git -C "$ADDON" rev-parse --verify --quiet "$base^{commit}" >/dev/null; then
      if git -C "$ADDON" merge-base --is-ancestor HEAD "$base"; then
        git -C "$ADDON" merge --quiet --ff-only "$base" >/dev/null 2>&1 \
          || not_here "the add-on could not be brought up to its origin"
      elif ! git -C "$ADDON" merge-base --is-ancestor "$base" HEAD; then
        not_here "the add-on and its origin have both changed since they last matched; a worker reconciles that first"
      fi
    fi
  fi
  printf 'refine: ready: %s\n' "$ADDON"
}

cmd_land() {
  local summary=$1 changed ahead=no base out
  case "$summary" in
    ''|*[[:cntrl:]]*) usage ;;
  esac
  [ -n "${summary//[[:space:]]/}" ] || usage
  check_addon
  base="refs/remotes/origin/$BRANCH"
  if [ -n "$ORIGIN" ] && git -C "$ADDON" rev-parse --verify --quiet "$base^{commit}" >/dev/null \
    && [ -n "$(git -C "$ADDON" rev-list "$base..HEAD" 2>/dev/null)" ]; then
    ahead=yes
  fi
  changed=$(first_change)
  if [ -z "$changed" ] && [ "$ahead" = no ]; then
    printf 'refine: nothing to land: the add-on has no changes\n'
    exit 1
  fi
  if [ -n "$changed" ]; then
    git -C "$ADDON" add -A >/dev/null 2>&1 || not_here "the add-on's changes could not be staged"
    if ! out=$(git -C "$ADDON" commit --quiet -m "refine: $summary" 2>&1); then
      not_here "the add-on's changes could not be committed: $(printf '%s\n' "$out" | sed -n 1p)"
    fi
    printf 'refine: landed %s: %s\n' "$(git -C "$ADDON" rev-parse --short HEAD)" "$summary"
  else
    printf 'refine: nothing new to commit; sending the refine already landed here\n'
  fi

  "$SCRIPT_DIR/fm-opt-in-skills.sh" sync "$FM_ROOT" || true

  if [ -z "$ORIGIN" ]; then
    printf 'refine: kept on this machine only: the add-on has no origin\n'
    return 0
  fi
  if out=$(git -C "$ADDON" push --quiet origin "HEAD:refs/heads/$BRANCH" 2>&1 </dev/null); then
    git -C "$ADDON" fetch --quiet origin 2>/dev/null || true
    printf "refine: saved to the add-on's origin\n"
  else
    printf "refine: kept on this machine only: sending it to the add-on's origin failed: %s\n" \
      "$(printf '%s\n' "$out" | sed -n '/./{p;q;}')"
  fi
}

case "${1:-}" in
  ready)
    [ $# -eq 1 ] || usage
    cmd_ready
    ;;
  land)
    [ $# -eq 2 ] || usage
    cmd_land "$2"
    ;;
  -h|--help) usage 0 ;;
  *) usage ;;
esac

#!/usr/bin/env bash
# tests/fm-refine.test.sh - bin/fm-refine.sh: an owner's refine lands in the
# home's own private add-on.
#
# ready names why a refine cannot land in the add-on (no add-on, an add-on that
# belongs to another GitHub account or is not private, an add-on off its default
# branch, with unsaved changes, or diverged from its origin) and otherwise brings
# a clean add-on up to its origin by fast-forward. land commits the change as
# one "refine:" commit, links a new add-on skill into the home's checkout, and
# saves the commit to the add-on's origin; a push that fails keeps the commit
# here and says so, and the next land sends it. That a refine survives an update
# is proven in tests/fm-update.test.sh, beside the update's own add-on cases.
#
# Every case uses a throwaway home, add-on and code checkout, so no case reads or
# writes this home. A github.com origin is reached through a git url rewrite to
# a local bare repository, with a stand-in for the GitHub CLI.
set -u

# shellcheck source=tests/lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

REFINE="$ROOT/bin/fm-refine.sh"
TMP_ROOT=$(fm_test_tmproot fm-refine)
fm_git_identity fmtest fmtest@example.invalid

# new_world <name>: a home, a code checkout that links skills like this one, a
# bare add-on origin with one commit, and the add-on cloned from it and named by
# the home's config/addon. Echoes the world directory.
new_world() {
  local w="$TMP_ROOT/$1"
  mkdir -p "$w/home/config" "$w/home/data" "$w/code/.agents/skills"
  git init -q "$w/code"
  cp "$ROOT/.gitignore" "$w/code/.gitignore"
  cp -R "$ROOT/.agents/opt-in-skills" "$w/code/.agents/opt-in-skills"
  git -C "$w/code" add -A
  git -C "$w/code" commit -qm init
  git init -q --bare -b main "$w/addon.git"
  git clone -q "$w/addon.git" "$w/seed" 2>/dev/null
  printf '# add-on\n' > "$w/seed/README.md"
  git -C "$w/seed" add -A
  git -C "$w/seed" commit -qm a1
  git -C "$w/seed" push -q origin main
  git clone -q "$w/addon.git" "$w/addon"
  printf 'path = %s\n' "$w/addon" > "$w/home/config/addon"
  printf '%s\n' "$w"
}

# fake_gh <world>: a stand-in GitHub CLI; <world>/gh/login holds the signed-in
# account (absent: not signed in) and <world>/gh/<owner>/<repo>.visibility each
# repository's visibility.
fake_gh() {
  local bin
  bin=$(fm_fakebin "$1")
  mkdir -p "$1/gh"
  cat > "$bin/gh" <<'EOF'
#!/usr/bin/env bash
state=${FAKE_GH_STATE:?}
printf '%s\n' "$*" >> "$state/calls"
case "$1 $2" in
  "api user") [ -s "$state/login" ] && cat "$state/login" ;;
  "repo view") [ -s "$state/login" ] && cat "$state/$3.visibility" ;;
  *) echo "fake gh: unexpected call: $*" >&2; exit 64 ;;
esac
EOF
  chmod +x "$bin/gh"
}

# on_github <world> <owner/repo> <visibility>: make the add-on's origin the
# github.com repository <owner/repo>, reached through the world's bare origin.
on_github() {
  local w=$1 url="https://github.com/$2"
  fake_gh "$w"
  mkdir -p "$(dirname "$w/gh/$2")"
  printf '%s\n' "$3" > "$w/gh/$2.visibility"
  git -C "$w/addon" remote set-url origin "$url"
  git -C "$w/addon" config "url.$w/addon.git.insteadOf" "$url"
}

refine() {  # <world> <args...>
  local w=$1
  shift
  env -u FM_CONFIG_OVERRIDE PATH="$w/fakebin:$PATH" FAKE_GH_STATE="$w/gh" \
    FM_ROOT_OVERRIDE="$w/code" FM_HOME="$w/home" "$REFINE" "$@" 2>&1
}

# push_from_seed <world> <file> <text>: someone else saves a change to the
# add-on's origin.
push_from_seed() {
  git -C "$1/seed" pull -q --ff-only origin main
  printf '%s\n' "$3" > "$1/seed/$2"
  git -C "$1/seed" add -A
  git -C "$1/seed" commit -qm "seed $2"
  git -C "$1/seed" push -q origin main
}

test_a_home_without_an_addon_is_not_here() {
  local w out code
  w=$(new_world none)
  rm -f "$w/home/config/addon"
  out=$(refine "$w" ready); code=$?
  expect_code 1 "$code" "ready with no add-on"
  assert_contains "$out" "refine: not here: this home has no add-on" "no add-on must be named"
  out=$(refine "$w" land "anything"); code=$?
  expect_code 1 "$code" "land with no add-on"
  pass "a home with no add-on says a refine cannot land in one"
}

test_a_refine_lands_as_one_commit_saved_to_the_origin() {
  local w out code addon
  w=$(new_world land)
  push_from_seed "$w" notes.md "from elsewhere"
  out=$(refine "$w" ready); code=$?
  expect_code 0 "$code" "ready on a clean add-on behind its origin"
  addon=$(cd "$w/addon" && pwd -P)
  assert_equals "refine: ready: $addon" "$out" "ready must name the add-on checkout"
  assert_equals "from elsewhere" "$(cat "$w/addon/notes.md")" "ready must bring the add-on up to its origin"

  mkdir -p "$w/addon/.agents/skills/my-way"
  printf -- '---\nname: my-way\n---\nDo it my way.\n' > "$w/addon/.agents/skills/my-way/SKILL.md"
  out=$(refine "$w" land "keep my way of doing it"); code=$?
  expect_code 0 "$code" "land"
  assert_contains "$out" "refine: landed $(git -C "$w/addon" rev-parse --short HEAD): keep my way of doing it" \
    "land must name the commit and the summary"
  assert_contains "$out" "refine: saved to the add-on's origin" "land must say the refine was saved"
  assert_equals "refine: keep my way of doing it" "$(git -C "$w/addon" log -1 --format=%s)" \
    "the refine must be one commit named for it"
  assert_equals "$(git -C "$w/addon" rev-parse HEAD)" "$(git -C "$w/addon.git" rev-parse main)" \
    "the refine must be on the add-on's origin"
  assert_equals "$addon/.agents/skills/my-way" "$(readlink "$w/code/.agents/skills/my-way")" \
    "a new add-on skill must be linked into the home's checkout"
  assert_equals "" "$(git -C "$w/code" status --porcelain)" "the linked skill must leave the checkout clean"

  out=$(refine "$w" land "again"); code=$?
  expect_code 1 "$code" "land with nothing changed"
  assert_contains "$out" "refine: nothing to land: the add-on has no changes" "an empty land must say so"
  pass "a refine lands as one commit, links its skill, and is saved to the add-on's origin"
}

test_an_addon_that_cannot_take_a_refine_is_named() {
  local w out code
  w=$(new_world guards)
  printf 'half done\n' > "$w/addon/draft.md"
  out=$(refine "$w" ready); code=$?
  expect_code 1 "$code" "ready with unsaved changes"
  assert_contains "$out" "refine: not here: the add-on already has changes not saved yet, starting with draft.md" \
    "unsaved changes must be named"
  rm -f "$w/addon/draft.md"

  git -C "$w/addon" checkout -q -b side
  out=$(refine "$w" ready); code=$?
  expect_code 1 "$code" "ready off the default branch"
  assert_contains "$out" "refine: not here: the add-on is on side, not its default branch main" \
    "the wrong branch must be named"
  git -C "$w/addon" checkout -q main

  printf 'mine\n' > "$w/addon/mine.md"
  git -C "$w/addon" add -A
  git -C "$w/addon" commit -qm mine
  push_from_seed "$w" theirs.md "theirs"
  out=$(refine "$w" ready); code=$?
  expect_code 1 "$code" "ready on a diverged add-on"
  assert_contains "$out" "refine: not here: the add-on and its origin have both changed" \
    "a diverged add-on must be named"
  assert_equals "mine" "$(git -C "$w/addon" log -1 --format=%s)" "a diverged add-on must be left as it is"
  pass "unsaved changes, the wrong branch and a diverged origin are named and left alone"
}

test_only_the_owners_own_private_github_addon_takes_a_refine() {
  local w out code before
  w=$(new_world github)
  on_github "$w" team-org/starship-team PRIVATE
  out=$(refine "$w" ready); code=$?
  expect_code 1 "$code" "ready while not signed in to GitHub"
  assert_contains "$out" "refine: not here: GitHub cannot confirm that the add-on github.com/team-org/starship-team is your own" \
    "a sign-in GitHub cannot confirm must be named"

  printf 'someone\n' > "$w/gh/login"
  before=$(git -C "$w/addon" rev-parse HEAD)
  printf 'mine\n' > "$w/addon/mine.md"
  out=$(refine "$w" land "mine"); code=$?
  expect_code 1 "$code" "land in an add-on of another account"
  assert_contains "$out" "refine: not here: the add-on github.com/team-org/starship-team belongs to team-org, not to your GitHub account someone, so a change there would reach everyone who uses it" \
    "an add-on of another account must be refused with the reason"
  assert_equals "$before" "$(git -C "$w/addon" rev-parse HEAD)" "a refused land must commit nothing"
  rm -f "$w/addon/mine.md"

  on_github "$w" someone/starship-someone PUBLIC
  out=$(refine "$w" ready); code=$?
  expect_code 1 "$code" "ready on a public add-on"
  assert_contains "$out" "is not private, so a change there would be public" "a public add-on must be refused"

  on_github "$w" someone/starship-someone PRIVATE
  printf 'Someone\n' > "$w/gh/login"
  out=$(refine "$w" ready); code=$?
  expect_code 0 "$code" "ready on the owner's own private add-on, whatever the account name's case"
  printf 'mine\n' > "$w/addon/mine.md"
  out=$(refine "$w" land "mine"); code=$?
  expect_code 0 "$code" "land in the owner's own private add-on"
  assert_contains "$out" "refine: saved to the add-on's origin" "the owner's own add-on must take the refine"
  assert_equals "$(git -C "$w/addon" rev-parse HEAD)" "$(git -C "$w/addon.git" rev-parse main)" \
    "the refine must reach the add-on's GitHub origin"
  pass "only the owner's own private GitHub add-on takes a refine"
}

# Every spelling git accepts for a github.com origin, and a push URL that differs
# from the fetch URL, still runs the ownership guard; before, these counted as
# an origin on another host and a team's add-on took the refine.
test_every_spelling_of_a_github_origin_is_guarded() {
  local w out code url before
  w=$(new_world spellings)
  fake_gh "$w"
  printf 'someone\n' > "$w/gh/login"
  before=$(git -C "$w/addon" rev-parse HEAD)
  for url in \
    http://github.com/team-org/starship-team \
    https://someone@github.com/team-org/starship-team.git \
    https://someone:token@www.github.com/Team-Org/starship-team/ \
    ssh://git@github.com:22/team-org/starship-team.git \
    ssh://github.com/team-org/starship-team \
    git@github.com:team-org/starship-team.git \
    github.com:/team-org/starship-team; do
    git -C "$w/addon" remote set-url origin "$url"
    out=$(refine "$w" ready); code=$?
    expect_code 1 "$code" "ready with origin $url"
    assert_contains "$out" "refine: not here: the add-on github.com/team-org/starship-team belongs to team-org" \
      "origin $url must be read as the team's github.com repository"
  done

  git -C "$w/addon" remote set-url origin "$w/addon.git"
  git -C "$w/addon" config remote.origin.pushurl https://github.com/team-org/starship-team
  printf 'mine\n' > "$w/addon/mine.md"
  out=$(refine "$w" land "mine"); code=$?
  expect_code 1 "$code" "land whose push URL is a team's github.com repository"
  assert_contains "$out" "belongs to team-org" "the push URL must be guarded too"
  assert_equals "$before" "$(git -C "$w/addon" rev-parse HEAD)" "a refused land must commit nothing"
  rm -f "$w/addon/mine.md"
  git -C "$w/addon" config --unset remote.origin.pushurl

  for url in https://github.com/team-org git@github.com-work:team-org/starship-team; do
    git -C "$w/addon" remote set-url origin "$url"
    out=$(refine "$w" ready); code=$?
    expect_code 1 "$code" "ready with unreadable origin $url"
    assert_contains "$out" "refine: not here: the add-on's origin names github.com in a form that cannot be read as owner/repo" \
      "origin $url must be refused rather than counted as the owner's own"
  done
  pass "every spelling of a github.com origin, and its push URL, runs the ownership guard"
}

# fake_floater <world>: a stand-in running desk floater of the world's code
# checkout, and a launcher that records each launch in <world>/launched.
fake_floater() {
  local w=$1 app="$1/code/desk-floater/.build/DeskFloater.app/Contents/MacOS/DeskFloater"
  mkdir -p "$(dirname "$app")" "$w/code/bin"
  printf '#!/usr/bin/env bash\nwhile :; do sleep 1; done\n' > "$app"
  # shellcheck disable=SC2016 # $FM_HOME is the launcher's own, read when it runs
  printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$FM_HOME" >> "%s/launched"\n' "$w" > "$w/code/bin/fm-desk-floater.sh"
  chmod +x "$app" "$w/code/bin/fm-desk-floater.sh"
  "$app" >/dev/null 2>&1 &
  printf '%s\n' "$!"
}

# The owner picked a 15 second stay in the floater's menu, then says "Refine:
# make replies stay 30 seconds": the refine's stay wins, the motion the owner
# picked stays, and a running floater restarts to read the new settings.
test_a_floater_refine_wins_over_an_earlier_pick_and_restarts_the_floater() {
  local w out code pid picks
  w=$(new_world floater)
  picks="$w/home/state/desk-voice/reply-motion"
  mkdir -p "$(dirname "$picks")"
  printf 'motion=full\nlast=full\nstay=15\n' > "$picks"
  pid=$(fake_floater "$w")
  out=$(refine "$w" ready); code=$?
  expect_code 0 "$code" "ready"
  mkdir -p "$w/addon/desk-floater"
  printf '# my floater\nstay = 30\n' > "$w/addon/desk-floater/settings"
  out=$(refine "$w" land "make replies stay 30 seconds"); code=$?
  expect_code 0 "$code" "land a floater setting"
  assert_equals "$(printf 'motion=full\nlast=full')" "$(cat "$picks")" \
    "the refine must clear the earlier stay pick and keep the motion pick"
  assert_contains "$out" "refine: restarted the desk floater so it reads the new settings" "land must say it restarted the floater"
  if kill -0 "$pid" 2>/dev/null; then
    kill "$pid" 2>/dev/null
    fail "the running floater must be quit"
  fi
  assert_equals "$w/home" "$(cat "$w/launched")" "the floater must be launched again for this home"

  printf 'accent = #ff8800\nstay = 30\n' > "$w/addon/desk-floater/settings"
  printf 'stay=8\n' >> "$picks"
  out=$(refine "$w" land "orange accent"); code=$?
  expect_code 0 "$code" "land a colour"
  assert_contains "$(cat "$picks")" "stay=8" "a refine that leaves the stay as it was must keep a later pick"
  assert_equals "1" "$(wc -l < "$w/launched" | tr -d ' ')" "a floater that is not running must not be launched"

  printf 'notes\n' > "$w/addon/notes.md"
  pid=$(fake_floater "$w")
  out=$(refine "$w" land "notes"); code=$?
  expect_code 0 "$code" "land outside the floater settings"
  kill -0 "$pid" 2>/dev/null || fail "a refine that leaves the floater settings alone must not quit the floater"
  kill "$pid" 2>/dev/null
  assert_equals "1" "$(wc -l < "$w/launched" | tr -d ' ')" "a refine outside the floater settings must not relaunch it"
  pass "a floater refine wins over an earlier menu pick and restarts a running floater"
}

test_a_failed_push_keeps_the_refine_here_and_the_next_land_sends_it() {
  local w out code
  w=$(new_world offline)
  out=$(refine "$w" ready); code=$?
  expect_code 0 "$code" "ready"
  mv "$w/addon.git" "$w/addon-away.git"
  printf 'one\n' > "$w/addon/one.md"
  out=$(refine "$w" land "first"); code=$?
  expect_code 0 "$code" "land while the origin is away"
  assert_contains "$out" "refine: kept on this machine only: sending it to the add-on's origin failed" \
    "a failed push must say the refine stayed here"
  assert_equals "refine: first" "$(git -C "$w/addon" log -1 --format=%s)" "the refine must be committed here"

  mv "$w/addon-away.git" "$w/addon.git"
  out=$(refine "$w" land "first"); code=$?
  expect_code 0 "$code" "land with only an unsent refine"
  assert_contains "$out" "refine: nothing new to commit; sending the refine already landed here" \
    "land must send an unsent refine"
  assert_contains "$out" "refine: saved to the add-on's origin" "the unsent refine must be saved"
  assert_equals "$(git -C "$w/addon" rev-parse HEAD)" "$(git -C "$w/addon.git" rev-parse main)" \
    "the unsent refine must reach the origin"
  pass "a failed push keeps the refine here, and the next land sends it"
}

test_misuse_exits_2() {
  local w code
  w=$(new_world misuse)
  refine "$w" >/dev/null; code=$?
  expect_code 2 "$code" "no command"
  refine "$w" land >/dev/null; code=$?
  expect_code 2 "$code" "land with no summary"
  refine "$w" land "  " >/dev/null; code=$?
  expect_code 2 "$code" "land with a blank summary"
  refine "$w" land "$(printf 'two\nlines')" >/dev/null; code=$?
  expect_code 2 "$code" "land with two lines"
  refine "$w" ready extra >/dev/null; code=$?
  expect_code 2 "$code" "ready with an argument"
  refine "$w" --help >/dev/null; code=$?
  expect_code 0 "$code" "--help"
  pass "misuse exits 2 and --help exits 0"
}

test_a_home_without_an_addon_is_not_here
test_a_refine_lands_as_one_commit_saved_to_the_origin
test_an_addon_that_cannot_take_a_refine_is_named
test_only_the_owners_own_private_github_addon_takes_a_refine
test_every_spelling_of_a_github_origin_is_guarded
test_a_floater_refine_wins_over_an_earlier_pick_and_restarts_the_floater
test_a_failed_push_keeps_the_refine_here_and_the_next_land_sends_it
test_misuse_exits_2

echo "# fm-refine.test.sh: all assertions passed"

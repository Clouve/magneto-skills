#!/bin/bash
# ============================================================================
# tests/lib/df-volume, the df the LimeSurvey and SuiteCRM test stacks put in
# their app containers
# ============================================================================
# Runs it as /usr/local/bin/df in a Debian container (php:8.3-apache, the base
# the app images share) with Docker volumes mounted the way the LimeSurvey stack
# mounts them: html at /var/www/html and upload at /var/www/html/upload. Both
# volumes sit on this machine's disk, so du -x walks from html into upload.
#
#   - A volume mounted inside another doesn't count in its parent: with 10 MB in
#     html and 30 MB in upload, html reads about 10 MB used. A deployment gives
#     upload/ a disk of its own, so that is what its df reads too.
#   - The same holds one level further down (a volume inside upload) and for a
#     mount point with a space in its name, which /proc/self/mounts writes as
#     \040. A tmpfs inside html, which du -x never counted, isn't taken off a
#     second time.
#   - Free is the real df's, size is used plus free, and the percentage is of
#     that size, rounded up as df rounds it.
#   - For a path the real df prints nothing about, it prints nothing too and
#     exits with df's status. With a good path beside it, the good one's line
#     is the one df-volume prints alone; a 100 MB write between the two reads
#     may move its free space (and so its size and percentage), nothing else.
#
# Needs Docker. Names its container and volumes with DFV_TEST_PREFIX (default
# dfv-test-<PID>-, so two runs on one machine keep apart; D503-1182) and removes them at the end.
#
# Usage: bash tests/df-volume.test.sh   (exit 0 = all pass)
# ============================================================================

set -uo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
prefix="${DFV_TEST_PREFIX:-dfv-test-$$-}"
image="${DFV_TEST_IMAGE:-php:8.3-apache}"
box="${prefix}app"

pass=0
fail=0
ok()  { pass=$((pass + 1)); printf '  ok   %s\n' "$1"; }
bad() { fail=$((fail + 1)); printf '  FAIL %s\n' "$1"; [ -n "${2:-}" ] && printf '%s\n' "$2" | sed 's/^/       | /'; }

# The check for pipes into a grep that stops early (D501-415, D501-431): tests/lib/early-grep.sh says why.
# shellcheck source=lib/early-grep.sh
. "${here}/lib/early-grep.sh"
early_grep_check ok bad "${here}/df-volume.test.sh" "${here}/lib/df-volume" ||
    bad "tests/lib/early-grep.sh is there and runs"

cleanup() {
    docker rm -f "${box}" > /dev/null 2>&1
    docker volume rm "${prefix}html" "${prefix}upload" "${prefix}deep" "${prefix}spaced" > /dev/null 2>&1
}
trap cleanup EXIT
cleanup

mib=1048576
# used_of LINE: the used column of a df line.
used_of() { awk '{ print $3 }' <<< "$1"; }
# about NAME WANT LINE: LINE's used column is WANT MB, or up to 1 MB more for the folders' own blocks.
about() {
    local got
    got="$(used_of "$3")"
    if [[ "${got}" =~ ^[0-9]+$ ]] && [ "${got}" -ge $(($2 * mib)) ] && [ "${got}" -le $((($2 + 1) * mib)) ]; then
        ok "$1"
    else bad "$1" "want about $2 MB used, got: $3"; fi
}
inside() { docker exec "${box}" sh -c "$1"; }

echo "df-volume"
if ! docker run -d --name "${box}" --memory 256m \
    -v "${prefix}html:/var/www/html" -v "${prefix}upload:/var/www/html/upload" \
    -v "${prefix}deep:/var/www/html/upload/deep" -v "${prefix}spaced:/var/www/html/two words" \
    --tmpfs /var/www/html/scratch:size=32m \
    "${image}" sleep infinity > /dev/null ||
    ! docker cp -q "${here}/lib/df-volume" "${box}:/usr/local/bin/df"; then
    bad "the container starts with tests/lib/df-volume as its df"
    echo "df-volume: ${pass} passed, ${fail} failed"
    exit 1
fi
inside 'head -c 10485760 /dev/urandom > /var/www/html/ten &&
    head -c 31457280 /dev/urandom > /var/www/html/upload/thirty &&
    head -c 5242880 /dev/urandom > /var/www/html/upload/deep/five &&
    head -c 3145728 /dev/urandom > "/var/www/html/two words/three" &&
    head -c 8388608 /dev/urandom > /var/www/html/scratch/eight && sync'

html="$(inside 'df -PB1 /var/www/html' | awk 'NR == 2')"
about "html reads 10 MB used: upload's 30 MB and the other volumes' aren't in it" 10 "${html}"
upload="$(inside 'df -PB1 /var/www/html/upload' | awk 'NR == 2')"
about "upload reads 30 MB: the volume inside it isn't counted either" 30 "${upload}"
deep="$(inside 'df -PB1 /var/www/html/upload/deep' | awk 'NR == 2')"
about "and that volume reads its own 5 MB" 5 "${deep}"
spaced="$(inside 'df -PB1 "/var/www/html/two words"' | awk 'NR == 2')"
about "a volume whose mount point has a space in its name reads its own 3 MB" 3 "${spaced}"
both="$(inside 'df -PB1 /var/www/html /var/www/html/upload')"
is_two="$(awk 'NR == 2 { a = $3 } NR == 3 { b = $3 } END { print NR " " a " " b }' <<< "${both}")"
want_two="3 $(used_of "${html}") $(used_of "${upload}")"
name="two paths in one call read as they do one at a time"
if [ "${is_two}" = "${want_two}" ]; then ok "${name}"
else bad "${name}" "want lines, html, upload: ${want_two}; got: ${is_two}"; fi

real_free="$(inside '/usr/bin/df -PB1 /var/www/html' | awk 'NR == 2 { print $4 }')"
if awk -v free="${real_free}" '{ d = $4 - free; if (d < 0) d = -d; exit !(free != "" && d <= 1073741824) }' \
    <<< "${html}"; then
    ok "free is the real df's, give or take 1 GB"
else bad "free is the real df's, give or take 1 GB" "${html} (real free ${real_free})"; fi
if awk '{ exit !($2 > 0 && $2 == $3 + $4 && $5 == int(($3 * 100 + $2 - 1) / $2) "%") }' <<< "${html}"; then
    ok "size is used plus free, and the percentage is of that size, rounded up"
else bad "size is used plus free, and the percentage is of that size, rounded up" "${html}"; fi

out="$(docker exec "${box}" df -PB1 /no/such/folder 2> /dev/null)"
code=$?
real="$(docker exec "${box}" /usr/bin/df -PB1 /no/such/folder 2> /dev/null)"
real_code=$?
name="a path df can't read prints nothing, as the real df prints nothing"
if [ -z "${out}" ] && [ -z "${real}" ]; then ok "${name}"
else bad "${name}" "df-volume printed [${out}], the real df [${real}]"; fi
if [ "${code}" -eq "${real_code}" ] && [ "${code}" -ne 0 ]; then ok "and exits with the real df's status (${real_code})"
else bad "and exits with the real df's status" "df-volume ${code}, the real df ${real_code}"; fi
err="$(docker exec "${box}" df -PB1 /no/such/folder 2>&1 > /dev/null)"
if [[ "${err}" == *"/no/such/folder"* ]]; then ok "and the real df's message goes to stderr"
else bad "and the real df's message goes to stderr" "${err}"; fi
# The disk changes between this read and html's, 38 lines up: other work on the machine writes to it. A 100 MB file on
# the same disk (in the "two words" volume, outside html's count) makes sure it does here (D503-163).
inside 'head -c 104857600 /dev/urandom > "/var/www/html/two words/hundred" && sync'
mixed="$(docker exec "${box}" df -PB1 /var/www/html /no/such/folder 2> /dev/null)"
code=$?
inside 'rm -f "/var/www/html/two words/hundred" && sync'
name="with one good path and one bad, the good one's line and df's failure"
# The good line against html's: the same filesystem, used (du's count of the volume, which nothing changed) and mount
# point, and free within 1 GB, as above; its size and percentage come from its own used and free.
if [ "$(awk 'END { print NR }' <<< "${mixed}")" = 2 ] && [ "${code}" -ne 0 ] &&
    awk -v html="${html}" 'BEGIN { split(html, h) }
        NR == 2 { d = $4 - h[4]; if (d < 0) d = -d
            exit !(NF == 6 && $1 == h[1] && $3 == h[3] && $6 == h[6] && d <= 1073741824 &&
                $2 > 0 && $2 == $3 + $4 && $5 == int(($3 * 100 + $2 - 1) / $2) "%") }' <<< "${mixed}"; then
    ok "${name}"
else bad "${name}" "status ${code}, html read earlier: ${html}
${mixed}"; fi

echo "df-volume: ${pass} passed, ${fail} failed"
[ "${fail}" -eq 0 ]

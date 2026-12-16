#!/usr/bin/env bash
# Drives the perp demo end to end against a local gnodev: seed the vault,
# deposit, open a long, move the price, close, withdraw, then liquidate a
# short. Every step asserts; exit 0 means the whole scenario held.
#
#   make perp-scenario GNOROOT=/path/to/gnolang/gno
#
# It builds gnodev and gnokey from $GNOROOT into a temp dir, starts gnodev on
# the two perp packages (the first start loads the whole workspace, about a
# minute), and uses throwaway keys in a temp keyring: no real key is touched.
set -euo pipefail

: "${GNOROOT:?set GNOROOT to a gnolang/gno checkout}"
ROOT=$(cd "$(dirname "$0")/.." && pwd)
WORK=$(mktemp -d)
PORT=${PORT:-36657}
RPC=127.0.0.1:$PORT
CHAIN=dev
PKG=gno.land/r/moul/x/perpdemo/v0
PW=perp-scenario-throwaway
KH=$WORK/keys
GNOKEY=$WORK/gnokey
GNODEV_PID=

cleanup() {
	[ -n "$GNODEV_PID" ] && kill "$GNODEV_PID" 2>/dev/null || true
	rm -rf "$WORK"
}
trap cleanup EXIT

step() { printf '\n== %s\n' "$*"; }
fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }

step "build gnodev and gnokey from $GNOROOT"
go -C "$GNOROOT/contribs/gnodev" build -o "$WORK/gnodev" . 2>/dev/null
go -C "$GNOROOT" build -o "$GNOKEY" ./gno.land/cmd/gnokey 2>/dev/null

step "throwaway keys"
# test1 is the well-known gnodev premine and deploy key: it deploys the realm,
# so it is the realm owner, i.e. the oracle admin.
TEST1_MNEMONIC="source bonus chronic canvas draft south burst lottery vacant surface solve popular case indicate oppose farm nothing bullet exhibit title speed wink action roast"
addkey() { # name mnemonic
	printf '%s\n%s\n%s\n' "$2" "$PW" "$PW" |
		"$GNOKEY" add -home "$KH" -recover -insecure-password-stdin "$1" >"$WORK/add.log" 2>&1 ||
		{ cat "$WORK/add.log"; fail "gnokey add $1"; }
}
addkey admin "$TEST1_MNEMONIC"
for name in alice bob carol; do
	addkey "$name" "$("$GNOKEY" generate)"
done
addr() { "$GNOKEY" list -home "$KH" | sed -n "s/^[0-9]*. $1 .*addr: \(g1[a-z0-9]*\) .*/\1/p"; }
ALICE=$(addr alice) BOB=$(addr bob) CAROL=$(addr carol)
[ -n "$ALICE" ] && [ -n "$BOB" ] && [ -n "$CAROL" ] || fail "could not read key addresses"

step "start gnodev"
cd "$ROOT"
if "$GNOKEY" query vm/qrender -remote "$RPC" -data "$PKG:" >/dev/null 2>&1; then
	fail "something already serves $RPC: stop it or set PORT"
fi
"$WORK/gnodev" local -root "$GNOROOT" -no-web -no-watch -no-replay \
	-node-rpc-listener "$RPC" ./p/moul/x/perp ./r/moul/x/perpdemo >"$WORK/gnodev.log" 2>&1 &
GNODEV_PID=$!
for _ in $(seq 1 180); do
	if "$GNOKEY" query vm/qrender -remote "$RPC" -data "$PKG:" >"$WORK/render.txt" 2>&1; then break; fi
	kill -0 "$GNODEV_PID" 2>/dev/null || { cat "$WORK/gnodev.log"; fail "gnodev exited"; }
	sleep 3
done
grep -q "Perp DEX demo" "$WORK/render.txt" || { cat "$WORK/render.txt"; fail "realm never rendered"; }

# tx KEY FUNC [SEND] [ARG...]: broadcast a call, print its result, fail on error.
tx() {
	local key=$1 fn=$2 send=${3:-} out
	shift 3 || shift $#
	local args=()
	for a in "$@"; do args+=(-args "$a"); done
	local sendflag=()
	[ -n "$send" ] && sendflag=(-send "$send")
	out=$(printf '%s\n' "$PW" | "$GNOKEY" maketx call -home "$KH" -insecure-password-stdin \
		-pkgpath "$PKG" -func "$fn" "${args[@]}" "${sendflag[@]}" \
		-gas-fee 1000000ugnot -gas-wanted 50000000 -broadcast -chainid "$CHAIN" -remote "$RPC" "$key" 2>&1) || {
		printf '%s\n' "$out"
		return 1
	}
	LAST=$out
	printf '%s\n' "$out" | sed -n '/^OK!/p;/^Data:/p' | head -n 3
}
# expect_fail MSG KEY FUNC [SEND] [ARG...]: the call must abort with MSG.
expect_fail() {
	local msg=$1 out
	shift
	if out=$(tx "$@" 2>&1); then fail "expected '$msg', the call succeeded"; fi
	printf '%s\n' "$out" | grep -q "$msg" || { printf '%s\n' "$out"; fail "expected '$msg'"; }
	echo "refused as expected: $msg"
}
render() { "$GNOKEY" query vm/qrender -remote "$RPC" -data "$PKG:"; }
expect_render() {
	render | grep -q -F "$1" || { render; fail "Render lacks: $1"; }
	echo "render ok: $1"
}
send_ugnot() {
	printf '%s\n' "$PW" | "$GNOKEY" maketx send -home "$KH" -insecure-password-stdin \
		-to "$2" -send "$3" -gas-fee 1000000ugnot -gas-wanted 5000000 -broadcast \
		-chainid "$CHAIN" -remote "$RPC" "$1" >/dev/null 2>&1 || fail "funding $2"
}

step "fund the traders"
for a in "$ALICE" "$BOB" "$CAROL"; do send_ugnot admin "$a" 100000000ugnot; done

step "1. admin deposits 100 GNOT in the vault for shares"
tx admin VaultDeposit 100000000ugnot
expect_render "| 100 GNOT | 100 GNOT | 100 GNOT | 0 GNOT | 0 GNOT | 100 | 1 |"

expect_fail "cooldown" admin VaultWithdraw "" 1000000

step "2. alice deposits 10 GNOT and goes long 0.0005 BTC on 5 GNOT margin"
tx alice Deposit 10000000ugnot
tx alice Open "" 500 5000000
expect_render "| long | 0.0005 BTC | 50000 GNOT | 5 GNOT | 5 GNOT | no |"

step "3. oracle +10%, alice closes: +2.5 GNOT"
tx admin SetPrice "" 55000000000
tx alice Close ""
printf '%s\n' "$LAST" | grep -q "2500000" || { printf '%s\n' "$LAST"; fail "alice should gain 2500000"; }
expect_render "| 97.5 GNOT | 97.5 GNOT | 100 GNOT | -2.5 GNOT | 0 GNOT | 100 | 0.975 |"

step "4. alice withdraws 12.5 GNOT"
tx alice Withdraw "" 12500000

step "5. bob goes short 0.001 BTC at 10x; a healthy position cannot be liquidated"
tx admin SetPrice "" 50000000000
tx bob Deposit 5000000ugnot
tx bob Open "" -1000 5000000
expect_fail "above maintenance" carol Liquidate "" "$BOB"

step "6. oracle +8%: bob is underwater, carol (the keeper) liquidates him"
tx admin SetPrice "" 54000000000
tx carol Liquidate "" "$BOB"
expect_render "*No open position.*"
expect_render "| 102.25 GNOT | 102.25 GNOT | 100 GNOT | 2.25 GNOT | 0 GNOT | 100 | 1.0225 |"

step "7. carol's keeper reward: 25% of bob's 1 GNOT equity, no more"
expect_fail "exceeds free balance" carol Withdraw "" 250001
tx carol Withdraw "" 250000

step "scenario passed"

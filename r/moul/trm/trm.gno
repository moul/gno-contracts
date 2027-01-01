// Package trm is a minimal universal dividend currency, a proof of concept of
// the Relative Theory of Money (https://trm.creationmonetaire.info) on gno.land.
// Demo of gno.land/p/moul/trm/v0, which does the monetary arithmetic.
//
// Members are admitted by a simplified web of trust: certsToJoin valid
// certifications from members. Every member co-creates the same UD each dtUD;
// it is minted on ClaimDU (and before every transfer), and paid out when the
// membership ends. Periods are compressed for a demo; the G1 values sit next
// to each constant.
//
// The state moves lazily: every call that changes something first brings the
// currency up to the block time, and Reevaluate does only that. Reads report
// the state as of that last update.
package trm

import (
	"chain/runtime/unsafe"
	"time"

	"gno.land/p/moul/kit/num/v0"
	ptrm "gno.land/p/moul/trm/v0"
	"gno.land/p/moul/xmath/v1"
	"gno.land/p/nt/grc20/v0"
	"gno.land/p/nt/ufmt/v0"
)

const (
	hour = 3600
	day  = 24 * hour

	dtUD         = hour     // one UD per hour; G1: daily
	dtReeval     = 7 * day  // reevaluated weekly; G1: every 182.625 days
	ud0          = 1148     // 11.48 TRMD; G1: 11.48 G1
	certsToJoin  = 5        // G1: 5
	certStock    = 100      // valid certifications an issuer may hold; G1: 100
	certPeriod   = hour     // between two certifications by one issuer; G1: 5 days
	certValidity = 60 * day // G1: 2 years
	membership   = 30 * day // validity of a membership, extended by Renew; G1: 1 year
)

type account struct {
	expires  int64             // end of membership, 0 when not a member
	first    int64             // index of the first unclaimed UD
	lastCert int64             // when it last certified someone
	received map[address]int64 // issuer -> when
	issued   map[address]int64 // receiver -> when
}

// due is a membership end. Every end is a (re)admission time plus the same
// period, so appending keeps the queue in time order.
type due struct {
	who address
	at  int64
}

var (
	token        *grc20.Token
	ledger       *grc20.PrivateLedger
	money        *ptrm.Money
	accounts     map[address]*account
	queue        []due
	n            int64 // members
	synced       int64 // block time of the last update
	bootstrapped bool  // the genesis set reached certsToJoin
)

func init(cur realm) {
	token, ledger = grc20.NewToken("TRM demo currency", "TRMD", 2, 0, cur)
	reset()
	// The MsgAddPackage signer is the first genesis member.
	deployer := unsafe.OriginCaller()
	if deployer.IsValid() {
		admit(deployer, acct(deployer), synced)
	}
}

// reset starts a new currency at the block time. The token ledger is kept.
func reset() {
	now := time.Now().Unix()
	money = ptrm.New(ptrm.Params{
		UD0: ud0, FirstUD: now + dtUD, FirstReeval: now + dtReeval,
		DtUD: dtUD, DtReeval: dtReeval, C2: ptrm.C2G1,
	}, 0)
	accounts = map[address]*account{}
	queue = nil
	n = 0
	synced = now
	bootstrapped = false
}

// Seed admits a genesis member without certifications. Only a member may call
// it, and only until the genesis set first reaches certsToJoin members.
func Seed(cur realm, who address) {
	from := caller(cur)
	now := sync()
	if !isMember(from) {
		panic("only a member may seed")
	}
	if bootstrapped {
		panic("bootstrap is over: join with certifications")
	}
	a := acct(who)
	if a.expires != 0 || !who.IsValid() {
		panic(who.String() + " cannot be seeded")
	}
	admit(who, a, now)
	bootstrapped = n >= certsToJoin
}

// Certify vouches for `to`, a candidate or a member. One certification per
// issuer per certPeriod, at most certStock valid at once, each valid
// certValidity. Certifying the same account again refreshes it.
func Certify(cur realm, to address) {
	from := caller(cur)
	now := sync()
	if !isMember(from) {
		panic("only a member may certify")
	}
	if to == from || !to.IsValid() {
		panic("cannot certify " + to.String())
	}
	a, b := accounts[from], acct(to)
	if now < a.lastCert+certPeriod {
		panic("one certification per hour")
	}
	prune(a.issued, now)
	prune(b.received, now)
	if _, again := a.issued[to]; !again && len(a.issued) >= certStock {
		panic("certification stock exhausted")
	}
	a.issued[to], b.received[from], a.lastCert = now, now, now
}

// Join makes the caller a member once it holds certsToJoin valid certifications.
func Join(cur realm) { enter(caller(cur), false) }

// Renew extends the caller's membership by `membership` from now, on the same
// condition as Join.
func Renew(cur realm) { enter(caller(cur), true) }

func enter(who address, renew bool) {
	now := sync()
	a := acct(who)
	if (a.expires != 0) != renew {
		panic("Join is for candidates, Renew for members")
	}
	if c := valid(a.received, now); c < certsToJoin {
		panic(ufmt.Sprintf("%d valid certifications, %d needed", c, certsToJoin))
	}
	admit(who, a, now)
}

// Leave ends the caller's membership and pays its unclaimed UDs.
func Leave(cur realm) {
	who := caller(cur)
	sync()
	if !isMember(who) {
		panic(who.String() + " is not a member")
	}
	leave(who, accounts[who])
}

// ClaimDU mints the caller's unclaimed UDs and returns the amount.
func ClaimDU(cur realm) int64 {
	who := caller(cur)
	if c := claim(who); c >= 0 {
		return c
	}
	panic(who.String() + " is not a member")
}

// claim brings the currency up to date and pays who's UDs, -1 for a non-member.
func claim(who address) int64 {
	sync()
	if !isMember(who) {
		return -1
	}
	return pay(who, accounts[who])
}

// Transfer sends amount, in hundredths of TRMD, after claiming the caller's UDs.
func Transfer(cur realm, to address, amount int64) {
	from := caller(cur)
	claim(from)
	checkErr(ledger.Transfer(from, to, amount))
}

// TransferDU sends an amount expressed in thousandths of the current UD,
// rounded down, after claiming the caller's UDs.
func TransferDU(cur realm, to address, milliDU int64) {
	from := caller(cur)
	if milliDU <= 0 {
		panic("amount must be positive")
	}
	claim(from)
	checkErr(ledger.Transfer(from, to, xmath.MulDiv(milliDU, money.UD, 1000)))
}

// Reevaluate brings the currency up to the block time: UDs, reevaluations and
// membership ends. Anyone may call it.
func Reevaluate(cur realm) { sync() }

// BalanceOf is who's balance including its unclaimed UDs, in hundredths of TRMD.
func BalanceOf(who address) int64 {
	b := token.BalanceOf(who)
	if isMember(who) {
		b += money.Unclaimed(accounts[who].first)
	}
	return b
}

// BalanceDU is BalanceOf relative to the current UD: "12.34 DU".
func BalanceDU(who address) string { return ptrm.DU(BalanceOf(who), money.UD) }

func CurrentUD() int64    { return money.UD }
func MonetaryMass() int64 { return money.Mass }
func MemberCount() int64  { return n }

// sync brings the currency up to now, ending each due membership at its own
// time: the UDs created before the end counted that member, later ones not.
func sync() int64 {
	now := time.Now().Unix()
	for len(queue) > 0 && queue[0].at <= now {
		d := queue[0]
		queue = queue[1:]
		if a := accounts[d.who]; a.expires == d.at {
			money.Tick(d.at-1, n)
			leave(d.who, a)
		}
	}
	money.Tick(now, n)
	synced = now
	return now
}

func admit(who address, a *account, now int64) {
	if a.expires == 0 {
		a.first = money.Index
		n++
	}
	a.expires = now + membership
	queue = append(queue, due{who, a.expires})
}

func leave(who address, a *account) {
	pay(who, a)
	a.expires = 0
	n--
}

func pay(who address, a *account) int64 {
	amount := money.Unclaimed(a.first)
	a.first = money.Index
	if amount > 0 {
		checkErr(ledger.Mint(who, amount))
	}
	return amount
}

func acct(who address) *account {
	a := accounts[who]
	if a == nil {
		a = &account{received: map[address]int64{}, issued: map[address]int64{}}
		accounts[who] = a
	}
	return a
}

func isMember(who address) bool {
	a := accounts[who]
	return a != nil && a.expires != 0
}

func valid(certs map[address]int64, now int64) int {
	c := 0
	for _, at := range certs {
		if at+certValidity > now {
			c++
		}
	}
	return c
}

func prune(certs map[address]int64, now int64) {
	var old []address
	for k, at := range certs {
		if at+certValidity <= now {
			old = append(old, k)
		}
	}
	for _, k := range old {
		delete(certs, k)
	}
}

func caller(cur realm) address {
	if !cur.IsCurrent() {
		panic("trm: stale realm token")
	}
	return cur.Previous().Address()
}

func checkErr(err error) {
	if err != nil {
		panic(err)
	}
}

func units(v int64) string { return num.DecFixed(v, 2) + " TRMD" }

func Render(path string) string {
	s := "# Universal dividend, a TRM demo\n\n" +
		"A universal dividend (UD) is money created at a regular interval, the same amount for every member, " +
		"so that every member co-creates the currency. " +
		"Its amount follows the money per member, so no generation is favoured over another: " +
		"see the [Relative Theory of Money](https://trm.creationmonetaire.info).\n\n"
	mn := "none yet"
	if n > 0 {
		mn = ptrm.DU(money.Mass/n, money.UD)
	}
	s += ufmt.Sprintf("- members (N): %d\n", n)
	s += "- monetary mass (M): " + units(money.Mass) + "\n"
	s += "- current UD: " + units(money.UD) + ", created every hour, reevaluated every 7 days\n"
	s += "- money per member (M/N): " + mn + "\n"
	s += "- as of " + date(synced) + "; `Reevaluate` brings it up to date\n"
	if path == "" {
		return s
	}
	who := address(path)
	if !who.IsValid() {
		return s + "\nNot an address.\n"
	}
	s += "\n## " + who.String() + "\n\n"
	s += "- balance: " + units(BalanceOf(who)) + ", " + BalanceDU(who) + "\n"
	if isMember(who) {
		s += "- member until " + date(accounts[who].expires) + "\n"
	} else {
		c := 0
		if a := accounts[who]; a != nil {
			c = valid(a.received, synced)
		}
		s += ufmt.Sprintf("- not a member: %d of %d certifications\n", c, certsToJoin)
	}
	return s
}

func date(t int64) string { return time.Unix(t, 0).UTC().Format(time.RFC3339) }

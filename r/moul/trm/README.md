# trm

A minimal universal dividend currency, a proof of concept of the Relative Theory of
Money ([TRM](https://trm.creationmonetaire.info)) on gno.land. Demo of
[`p/moul/trm`](../../../p/moul/trm), which does the arithmetic with the G1 rule; this realm
adds a web of trust and a GRC20 token, `TRMD`, 2 decimals, minted on claim only.

```
-func Seed       -args <addr>   genesis: a member adds one, until there are 5
-func Certify    -args <addr>   a member vouches for a candidate or a member
-func Join                      a candidate with 5 valid certifications
-func Renew                     a member, same condition, 30 more days
-func Leave
-func ClaimDU                   mint my unclaimed UDs
-func Transfer   -args <to> -args <hundredths of TRMD>
-func TransferDU -args <to> -args <thousandths of a UD>
-func Reevaluate                bring the currency up to the block time, anyone
```

Reads: `BalanceOf` (unclaimed UDs included), `BalanceDU`, `CurrentUD`, `MonetaryMass`,
`MemberCount`, and `Render` with `:<address>` for one balance. They report the state as of
the last call that changed something; `Reevaluate` refreshes it.

Periods are compressed for a demo:

| parameter | here | G1 |
|---|---|---|
| UD creation | every hour | daily |
| reevaluation | every 7 days | every 182.625 days |
| UD(0) | 11.48 | 11.48 G1 |
| certifications to join | 5 | 5 |
| certification stock, per issuer | 100 | 100 |
| between two certifications by one issuer | 1 hour | 5 days |
| certification validity | 60 days | 2 years |
| membership validity | 30 days | 1 year |

A membership that lapses, or a `Leave`, pays out the member's unclaimed UDs, as Duniter v2
does. Every UD is computed with the member count of its own time: memberships end in time
order, between UD creations.

Deliberately not here:

- **The distance rule.** Duniter v2 checks off chain that a candidate is within a few
  steps of most referent members; this POC skips it.
- **Real sybil resistance.** Five members can admit anyone, and the genesis set is whoever
  the deployer seeds. Losing certifications below 5 does not end a membership here; only
  the expiry and `Renew` check them.
- **Fees**, identities, revocation, smiths and everything else around the dividend.

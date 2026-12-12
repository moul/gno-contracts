# onyxbundle

Writes a deploy script that publishes a chain of this repository's packages on
**onyx-1** under a signer's namespace. It never signs and never dials: the output is
`.cache/onyx-bundle/NN/` (rewritten source, tests left out) and `deploy.sh`.

```sh
make onyx-bundle                                    # the affinity chain, under ONYX_NS
make onyx-bundle ARGS='$(ONYX_REPUBLISH)'           # every taken public path gets a new major
KEY=<key> sh .cache/onyx-bundle/deploy.sh           # the signer's job, not this tool's
```

Republishing means giving **every** package whose path is already taken a new major in
one run: one left on its old path stops `deploy.sh` midway (`set -eu`) with the chain
half-published. Two packages landing on one path are refused, `-out` is replaced only
when it is missing, empty or a previous bundle, and call arguments are single-quoted.

- The bundle's own `gno.land/{p,r}/moul/...` paths move to `gno.land/{p,r}/<ns>/...`.
- A `p/moul` or `r/moul` dependency outside the bundle (cow, kit/ui, md, realmpath) is
  imported from where its gnomod.toml `[[deployment]]` record says it lives on onyx-1.
  No record is an error.
- Anything else (`p/nt/...`, stdlibs) is onyx's genesis and is left as is.
- Max-deposit is `0.85 x 100 ugnot` per source byte for a `p/` package and `3.0 x` for a
  realm, plus 1 GNOT (measured on onyx: a package stores about 0.79 byte per source byte,
  a realm 2.33 to 2.75, from the two round-4 refusals). It is a cap, so headroom costs
  nothing. A `-call` gets 30,000,000 gas.
- Any chain id but `onyx-1` is refused.

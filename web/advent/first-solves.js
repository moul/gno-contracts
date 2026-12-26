const indexPage = 100;
const blockLimit = 1000;
const sealKey = (realm, day, address, commitment, ciphertext) =>
  [realm, day, address, commitment, ciphertext].join("\t");

async function confirmedSeals(doors, read, realm) {
  const seals = new Map();
  for (const { day, reviewed, solves } of doors) {
    if (!solves) continue;
    let found = 0;
    for (let start = 1; start <= reviewed && found < solves;) {
      const raw = await read(`Attempts(${day},${start})`);
      const rows = raw.trimEnd().split("\n").filter(Boolean).slice(0, reviewed - start + 1);
      if (!rows.length) throw new Error("Missing attempt history");
      for (const row of rows) {
        const [id, address, commitment, ciphertext, status, origin] = row.split("\t");
        if (Number(id) !== start++) throw new Error("Unexpected attempt order");
        if (status !== "3") continue;
        seals.set(sealKey(origin || realm, day, address, commitment, ciphertext), { day, address, realm: origin || realm });
        found++;
      }
    }
    if (found !== solves) throw new Error("Attempt history has not caught up");
  }
  return seals;
}

function comparePosition(a, b) {
  return a.block_height - b.block_height || a.index - b.index;
}

async function transactionPage(indexer, where, limit = indexPage) {
  const response = await fetch(indexer, {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    signal: AbortSignal.timeout(10_000),
    body: JSON.stringify({
      query: `query($where: FilterTransaction!, $limit: Int!) {
        getTransactions(where: $where, limit: $limit, order: { heightAndIndex: ASC }) {
          block_height index success
          messages { value { ... on MsgCall { caller pkg_path func args } } }
        }
      }`,
      variables: { where, limit },
    }),
  });
  if (!response.ok) throw new Error("The Onyx transaction index is out of reach");
  const { data, errors } = await response.json();
  const txs = data?.getTransactions;
  if (errors?.length || (txs !== null && !Array.isArray(txs))) throw new Error("Incomplete Onyx transaction history");
  return txs || [];
}

async function indexedPositions(indexer, seals) {
  const locations = new Map();
  const realms = new Set([...seals.values()].map(seal => seal.realm));
  for (const realm of realms) {
    // Limit the input to MsgCall. Other message types can match the union
    // filter vacuously, flooding the result with unrelated transactions.
    const messages = { typeUrl: { eq: "exec" }, value: { MsgCall: { pkg_path: { eq: realm } } } };
    let previous;
    const filter = { success: { eq: true }, messages };
    const record = txs => {
      for (const tx of txs) {
        if (!Number.isSafeInteger(tx.block_height) || !Number.isSafeInteger(tx.index) ||
            (previous && comparePosition(tx, previous) <= 0)) throw new Error("Unexpected transaction order");
        previous = tx;
        if (!tx.success) continue;
        for (const [message, { value }] of tx.messages.entries()) {
          if (value?.func !== "Submit" && value?.func !== "ReplaceGuess") continue;
          const key = sealKey(value.pkg_path, Number(value.args[0]), value.caller, value.args[1], value.args[2]);
          // The last matching call gives the time of the current seal.
          if (seals.has(key)) locations.set(key, { block_height: tx.block_height, index: tx.index, message });
        }
      }
    };

    let height = 0;
    for (;;) {
      const page = await transactionPage(indexer, { ...filter, block_height: { gt: height } });
      record(page);
      if (page.length < indexPage) break;
      // Finish the last block before advancing the height cursor.
      height = previous.block_height;
      const boundary = await transactionPage(indexer, { ...filter, block_height: { eq: height } }, blockLimit);
      if (boundary.length >= blockLimit || !boundary.some(tx => comparePosition(tx, previous) === 0)) {
        throw new Error("Incomplete transaction history at the page boundary");
      }
      record(boundary.filter(tx => tx.index > previous.index));
    }
  }
  return locations;
}

// rankBoard gives a board sorted by points its competition ranks: tied points
// share a rank and the next one skips past them (1, 2, 3, 3, 5). It keeps every
// row down to the last one sharing rank `top`, so a tie is never cut, and the
// viewer's own row wherever it falls, marked `extra` when below that line.
export function rankBoard(leaders, top = 10, viewer = "") {
  let rank = 0;
  const ranked = leaders.map((leader, index) => {
    if (!index || leader.points !== leaders[index - 1].points) rank = index + 1;
    return { ...leader, rank };
  });
  const shown = ranked.filter((leader) => leader.rank <= top);
  const mine = viewer ? ranked.find((leader) => leader.address === viewer && leader.rank > top) : null;
  return mine ? [...shown, { ...mine, extra: true }] : shown;
}

// Rebuild scores from all confirmed attempts, including players outside the
// realm's top 24. Use current-seal transaction order, not original attempt ID.
// The live board keeps the top `limit`; the season freeze asks for everyone.
export async function firstSolveScores(doors, read, realm, indexer, limit = 24) {
  const seals = await confirmedSeals(doors, read, realm);
  if (!seals.size) return [];
  const locations = await indexedPositions(indexer, seals);
  const players = new Map();
  const winners = new Map();
  for (const [key, { day, address }] of seals) {
    const position = locations.get(key);
    if (position === undefined) throw new Error("Missing transaction for a confirmed seal");
    if (!players.has(address)) players.set(address, { address, solves: 0, bonuses: 0 });
    const player = players.get(address);
    player.solves++;
    const previous = winners.get(day)?.position;
    const order = previous && (comparePosition(position, previous) || position.message - previous.message);
    if (!previous || order < 0) {
      winners.set(day, { player, position });
    }
  }
  for (const { player } of winners.values()) player.bonuses++;
  return [...players.values()]
    .map(player => ({ ...player, points: player.solves + player.bonuses }))
    .sort((a, b) => b.points - a.points || (a.address < b.address ? -1 : 1))
    .slice(0, limit);
}

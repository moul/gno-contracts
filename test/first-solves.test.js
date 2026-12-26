import assert from "node:assert/strict";
import { test } from "node:test";
import { firstSolveScores, rankBoard } from "../advent/first-solves.js";

test("rankBoard: ties share a rank, the next skips, and a tie on the cut line is kept whole", () => {
  const board = [9, 8, 7, 7, 6, 5, 5, 5, 1].map((points, i) => ({ address: `p${i}`, points }));
  const at = (rows) => rows.map(({ address, rank, extra }) => `${address}:${rank}${extra ? "+" : ""}`);
  assert.deepEqual(at(rankBoard(board, 6)), ["p0:1", "p1:2", "p2:3", "p3:3", "p4:5", "p5:6", "p6:6", "p7:6"]);
  assert.deepEqual(at(rankBoard(board, 3)), ["p0:1", "p1:2", "p2:3", "p3:3"]);
  assert.deepEqual(at(rankBoard(board, 3, "p8")), ["p0:1", "p1:2", "p2:3", "p3:3", "p8:9+"]);
  assert.deepEqual(at(rankBoard(board, 3, "p3")), ["p0:1", "p1:2", "p2:3", "p3:3"]); // already shown
  assert.deepEqual(rankBoard([], 10, "p0"), []);
});

const realm = "gno.land/r/moul/advent/v1";
const legacy = "gno.land/r/moul/advent/v0";
const indexer = "https://example.test";

function row(id, address, commitment, status = 3, origin = "") {
  return [id, address, commitment, "ciphertext", status, origin].join("\t");
}

function call(block_height, index, func, caller, day, commitment, pkg_path = realm, success = true) {
  return { block_height, index, success,
    messages: [{ value: { func, caller, pkg_path, args: [String(day), commitment, "ciphertext"] } }] };
}

function answer(txs) {
  return new Response(JSON.stringify({ data: { getTransactions: txs } }));
}

test("first-solve points use the latest matching seal in block order", async t => {
  const txs = [
    call(1, 0, "Submit", "amy", 1, "same"),
    call(2, 0, "Submit", "ben", 1, "ben"),
    call(2, 1, "ReplaceGuess", "amy", 1, "same"),
    call(3, 0, "Submit", "amy", 2, "carried", legacy),
    call(4, 0, "Submit", "ben", 2, "late"),
    call(5, 0, "ReplaceGuess", "ben", 1, "ben", realm, false),
  ];
  t.mock.method(globalThis, "fetch", async (_, req) => {
    const { where } = JSON.parse(req.body).variables;
    const pkg = where.messages.value.MsgCall.pkg_path.eq;
    assert.equal(where.messages.typeUrl.eq, "exec");
    return answer(txs.filter(tx => tx.messages[0].value.pkg_path === pkg));
  });
  const read = async expr => ({
    "Attempts(1,1)": [row(1, "amy", "same"), row(2, "ben", "ben")].join("\n"),
    "Attempts(2,1)": [row(1, "amy", "carried", 3, legacy), row(2, "ben", "late"), row(3, "cal", "pending", 1)].join("\n"),
  }[expr]);
  const result = await firstSolveScores([{ day: 1, reviewed: 2, solves: 2 }, { day: 2, reviewed: 2, solves: 2 }], read, realm, indexer);
  assert.deepEqual(result, [
    { address: "amy", solves: 2, bonuses: 1, points: 3 },
    { address: "ben", solves: 2, bonuses: 1, points: 3 },
  ]);
});

test("on v3, a seal carried over from v1 is dated by its v1 transaction", async t => {
  const v3 = "gno.land/r/g1magld5ptgzaktqcexxq0pgq5lmdf0kz6re8hlv/advent/v3";
  const v1 = "gno.land/r/g1f4k94fjje9tpeekkrnyv2qc7stwxdqp9vcfjg8/advent/v1";
  const txs = [
    call(10, 0, "Submit", "amy", 1, "early", v1),
    call(50, 0, "Submit", "ben", 1, "later", v3),
  ];
  const asked = [];
  t.mock.method(globalThis, "fetch", async (_, req) => {
    const pkg = JSON.parse(req.body).variables.where.messages.value.MsgCall.pkg_path.eq;
    asked.push(pkg);
    return answer(txs.filter(tx => tx.messages[0].value.pkg_path === pkg));
  });
  const read = async () => [row(1, "ben", "later"), row(2, "amy", "early", 3, v1)].join("\n");
  const result = await firstSolveScores([{ day: 1, reviewed: 2, solves: 2 }], read, v3, indexer);
  assert.deepEqual(asked.sort(), [v1, v3].sort());
  assert.deepEqual(result, [
    { address: "amy", solves: 1, bonuses: 1, points: 2 },
    { address: "ben", solves: 1, bonuses: 0, points: 1 },
  ]);
});

test("incomplete transaction history cannot award a first-solve bonus", async t => {
  t.mock.method(globalThis, "fetch", async () => answer([call(1, 0, "Submit", "amy", 1, "stale")]));
  const read = async () => row(1, "amy", "latest");
  await assert.rejects(firstSolveScores([{ day: 1, reviewed: 1, solves: 1 }], read, realm, indexer),
    /Missing transaction for a confirmed seal/);
});

test("the index cursor continues within the same block", async t => {
  const prior = Array.from({ length: 100 }, (_, i) => call(2, i, "Submit", "amy", 1, "stale"));
  const request = t.mock.method(globalThis, "fetch", async (_, init) => {
    const { where, limit } = JSON.parse(init.body).variables;
    if (where.block_height.gt === 0) return answer(prior);
    if (where.block_height.gt === 2) return answer(null);
    assert.deepEqual(where.block_height, { eq: 2 });
    assert.ok(limit > prior.length);
    return answer([...prior, call(2, 100, "ReplaceGuess", "amy", 1, "latest")]);
  });
  const read = async () => row(1, "amy", "latest");
  assert.deepEqual(await firstSolveScores([{ day: 1, reviewed: 1, solves: 1 }], read, realm, indexer),
    [{ address: "amy", solves: 1, bonuses: 1, points: 2 }]);
  assert.equal(request.mock.callCount(), 3);
});

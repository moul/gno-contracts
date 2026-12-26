import assert from "node:assert/strict";
import { test } from "node:test";
import { readFence, render } from "../lib/md.js";

test("fenced code preserves indentation and does not render embedded markup", () => {
  const lines = ["````go", "    ```", "<script>&</script>", "````", "After"];
  assert.deepEqual(readFence(lines, 0), { end: 3, text: "    ```\n<script>&</script>" });
  assert.equal(render(lines.join("\n")), "<pre><code>    ```\n&lt;script&gt;&amp;&lt;/script&gt;</code></pre>\n<p>After</p>");
});

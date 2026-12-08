// The commitment wire format mirrors tools/gnoel.
const utf8 = new TextEncoder();
const hex = (bytes) => Array.from(bytes, (b) => b.toString(16).padStart(2, "0")).join("");
const unhex = (value) => Uint8Array.from(value.match(/../g), (pair) => Number.parseInt(pair, 16));

export async function commitment({ chain, realm, day, address, salt, answer }) {
  const cleaned = answer.replace(/^[ \t\r\n]+|[ \t\r\n]+$/g, "");
  const message = ["gnoel/v1", chain, realm, day, address, hex(salt), cleaned].join("\n");
  return hex(new Uint8Array(await crypto.subtle.digest("SHA-256", utf8.encode(message))));
}

export async function sealGuess({ chain, realm, day, address, answer, publicKey }) {
  const cleaned = answer.replace(/^[ \t\r\n]+|[ \t\r\n]+$/g, "");
  const size = utf8.encode(cleaned).length;
  if (!size || size > 1024) throw new Error("Enter a guess of 1–1,024 bytes.");
  if (!/^[a-f0-9]{588}$/.test(publicKey)) throw new Error("This door has an invalid oracle key.");
  const key = await crypto.subtle.importKey("spki", unhex(publicKey), { name: "RSA-OAEP", hash: "SHA-256" }, false, ["encrypt"]);
  const salt = crypto.getRandomValues(new Uint8Array(32));
  const hash = await commitment({ chain, realm, day, address, salt, answer: cleaned });
  const ciphertext = await crypto.subtle.encrypt({ name: "RSA-OAEP", label: utf8.encode(hash) }, key, salt);
  return [String(day), hash, hex(new Uint8Array(ciphertext))];
}

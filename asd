# file: package.json
{
  "name": "rainbet-demo",
  "version": "1.0.0",
  "type": "module",
  "scripts": {
    "dev": "node server.mjs"
  },
  "dependencies": {
    "express": "^4.19.2"
  }
}
// file: server.mjs
// WHY: Simple, local, provably-fair demo (no real money).
import express from "express";
import crypto from "node:crypto";
import path from "node:path";
import { fileURLToPath } from "node:url";

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);

function bytes32() {
  return crypto.randomBytes(32);
}
function sha256(buf) {
  return crypto.createHash("sha256").update(buf).digest("hex");
}
function hmac256(keyBuf, msgStr) {
  return crypto.createHmac("sha256", keyBuf).update(msgStr).digest(); // Buffer
}

class ProvablyFairEngine {
  constructor() {
    this.reseed();
  }
  reseed() {
    const previous = this.serverSeed;
    const previousHash = this.serverSeedHash;
    this.serverSeed = bytes32();
    this.serverSeedHash = sha256(this.serverSeed);
    this.nonce = 0;
    // WHY: Return previous for audit (after user triggers reseed)
    return previous
      ? {
          revealServerSeed: previous.toString("hex"),
          previousServerSeedHash: previousHash
        }
      : null;
  }
  flip({ clientSeed, nonce, choice }) {
    const message = `${clientSeed}:${nonce}`;
    const digest = hmac256(this.serverSeed, message); // Buffer
    // Use first 4 bytes for uniform float in [0,1)
    const n =
      (digest.readUInt32BE(0) >>> 0) / 0x100000000; // 2^32
    const outcome = n < 0.5 ? "heads" : "tails";
    const win = choice === outcome;
    return {
      outcome,
      win,
      roll: n,
      digest: digest.toString("hex")
    };
  }
}

const engine = new ProvablyFairEngine();
const app = express();
app.use(express.json());

// API
app.get("/api/status", (_req, res) => {
  res.json({
    serverSeedHash: engine.serverSeedHash,
    nonce: engine.nonce
  });
});

app.post("/api/flip", (req, res) => {
  try {
    const { clientSeed, nonce, choice } = req.body ?? {};
    if (
      typeof clientSeed !== "string" ||
      !clientSeed ||
      (choice !== "heads" && choice !== "tails") ||
      !Number.isInteger(nonce) ||
      nonce < 0
    ) {
      return res.status(400).json({ error: "Invalid payload" });
    }
    // WHY: Do not trust client nonce; track monotonic nonce server-side to avoid disputes.
    if (nonce !== engine.nonce) {
      return res
        .status(409)
        .json({ error: "Nonce mismatch", expected: engine.nonce });
    }
    const result = engine.flip({ clientSeed, nonce, choice });
    engine.nonce += 1;
    res.json({
      ...result,
      used: { clientSeed, nonce, choice },
      serverSeedHash: engine.serverSeedHash
    });
  } catch (e) {
    res.status(500).json({ error: e?.message ?? "Internal error" });
  }
});

app.post("/api/reseed", (_req, res) => {
  const audit = engine.reseed();
  res.json({
    message: "Server reseeded. Use reveal to verify past plays.",
    ...audit,
    newServerSeedHash: engine.serverSeedHash,
    nonce: engine.nonce
  });
});

// Static UI
app.use(
  express.static(path.join(__dirname, "public"), {
    extensions: ["html"]
  })
);

// Start
const port = process.env.PORT ? Number(process.env.PORT) : 3000;
app.listen(port, () => {
  console.log(`RainBet demo running: http://localhost:${port}`);
  console.log(`ServerSeedHash: ${engine.serverSeedHash}`);
});
<!-- file: public/index.html -->
<!doctype html>
<html lang="en">
  <head>
    <meta charset="utf-8" />
    <title>RainBet Demo — Provably Fair Coin Flip</title>
    <meta name="viewport" content="width=device-width,initial-scale=1" />
    <style>
      :root { font-family: system-ui, -apple-system, Segoe UI, Roboto, sans-serif; }
      body { margin: 0; background: #0f1115; color: #e5e7eb; }
      .wrap { max-width: 860px; margin: 0 auto; padding: 24px; }
      .card { background: #151923; border: 1px solid #22283a; border-radius: 16px; padding: 20px; box-shadow: 0 4px 18px rgba(0,0,0,.3); }
      .row { display: flex; gap: 12px; flex-wrap: wrap; align-items: center; }
      input, button, select {
        background: #0f1320; color: #e5e7eb; border: 1px solid #2a3147; border-radius: 10px; padding: 10px 12px;
      }
      button { cursor: pointer; }
      .grid { display: grid; grid-template-columns: 1fr 1fr; gap: 14px; }
      .mono { font-family: ui-monospace, SFMono-Regular, Menlo, Consolas, monospace; }
      .muted { color: #9aa3b2; }
      .success { color: #86efac; }
      .danger { color: #fca5a5; }
      .badge { font-size: 12px; padding: 4px 8px; background: #0d1222; border: 1px solid #2a3147; border-radius: 999px; }
      .h { margin: 0 0 8px 0; }
      .sm { font-size: 13px; }
      .divider { height: 1px; background: #20263a; margin: 12px 0; }
    </style>
  </head>
  <body>
    <div class="wrap">
      <h1 class="h">RainBet Demo <span class="badge">Provably Fair • Local • No Real Money</span></h1>
      <div class="card">
        <div class="grid">
          <div>
            <h3 class="h">Play — Coin Flip</h3>
            <div class="row">
              <label>Choice</label>
              <select id="choice">
                <option value="heads">Heads</option>
                <option value="tails">Tails</option>
              </select>
              <label>Wager</label>
              <input id="wager" type="number" min="1" step="1" value="10" />
              <button id="flipBtn">Flip</button>
            </div>
            <div class="divider"></div>
            <div id="result"></div>
          </div>
          <div>
            <h3 class="h">Fairness</h3>
            <div class="sm">ServerSeedHash: <span id="ssh" class="mono"></span></div>
            <div class="sm">ClientSeed: <span id="cseed" class="mono"></span></div>
            <div class="sm">Nonce: <span id="nonce" class="mono"></span></div>
            <div class="row" style="margin-top:8px;">
              <button id="regenClient">New Client Seed</button>
              <button id="reseedServer">Reseed Server</button>
            </div>
            <div class="divider"></div>
            <div class="sm">Verify past plays: paste revealed ServerSeed</div>
            <div class="row">
              <input id="revealSeed" placeholder="revealServerSeed (hex)" style="flex:1" />
              <button id="verifyBtn">Verify Example</button>
            </div>
            <div id="verifyOut" class="sm mono muted"></div>
          </div>
        </div>
      </div>

      <div style="height:12px"></div>

      <div class="card">
        <h3 class="h">Balance (Play Money)</h3>
        <div class="row">
          <div class="sm">Balance: <span id="balance" class="mono"></span></div>
          <button id="resetBal">Reset</button>
        </div>
        <div class="sm muted">This is a teaching demo. Do not use with real funds. Gambling can be addictive—play responsibly.</div>
      </div>
    </div>

    <script>
      const $ = (id) => document.getElementById(id);
      const state = {
        serverSeedHash: null,
        clientSeed: null,
        nonce: 0,
        balance: 1000
      };

      function randomClientSeed() {
        const a = crypto.getRandomValues(new Uint8Array(16));
        return Array.from(a).map(b => b.toString(16).padStart(2,'0')).join('');
      }
      function save() {
        localStorage.setItem("rb_clientSeed", state.clientSeed);
        localStorage.setItem("rb_balance", String(state.balance));
      }
      function load() {
        state.clientSeed = localStorage.getItem("rb_clientSeed") || randomClientSeed();
        state.balance = Number(localStorage.getItem("rb_balance") || "1000");
      }
      async function status() {
        const r = await fetch("/api/status");
        const j = await r.json();
        state.serverSeedHash = j.serverSeedHash;
        state.nonce = j.nonce;
        render();
      }
      function render() {
        $("ssh").textContent = state.serverSeedHash ?? "";
        $("cseed").textContent = state.clientSeed;
        $("nonce").textContent = String(state.nonce);
        $("balance").textContent = state.balance.toFixed(2);
      }
      async function flip() {
        const choice = $("choice").value;
        const wager = Math.max(1, Number($("wager").value || 0));
        if (wager > state.balance) {
          $("result").innerHTML = `<span class="danger">Insufficient balance.</span>`;
          return;
        }
        const payload = { clientSeed: state.clientSeed, nonce: state.nonce, choice };
        const r = await fetch("/api/flip", { method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify(payload) });
        const j = await r.json();
        if (!r.ok) {
          $("result").innerHTML = `<span class="danger">Error: ${j.error}${j.expected !== undefined ? " (expected nonce " + j.expected + ")" : ""}</span>`;
          await status(); // resync nonce
          return;
        }
        const won = !!j.win;
        state.balance += won ? wager : -wager;
        state.nonce += 1;
        save();
        $("result").innerHTML = `
          <div class="${won ? "success" : "danger"}">${won ? "You won!" : "You lost."} Outcome: <b>${j.outcome}</b></div>
          <div class="sm mono muted">roll=${j.roll.toFixed(8)} digest=${j.digest.slice(0,16)}…</div>
        `;
        render();
      }
      async function reseedServer() {
        const r = await fetch("/api/reseed", { method: "POST" });
        const j = await r.json();
        // Show reveal so user can audit
        $("result").innerHTML = `
          <div class="sm">Reveal (copy to verify): <span class="mono">${j.revealServerSeed ?? "—"}</span></div>
          <div class="sm">Prev Hash: <span class="mono">${j.previousServerSeedHash ?? "—"}</span></div>
          <div class="sm">New Hash: <span class="mono">${j.newServerSeedHash}</span></div>
        `;
        await status();
      }
      async function verifyExample() {
        const reveal = $("revealSeed").value.trim();
        if (!/^[0-9a-f]{64}$/i.test(reveal)) {
          $("verifyOut").textContent = "Invalid hex seed.";
          return;
        }
        // Example: recompute digest for current clientSeed and nonce 0 (or edit as needed)
        const m = state.clientSeed + ":" + 0;
        // Web Crypto HMAC
        const key = await crypto.subtle.importKey("raw", hexToBuf(reveal), { name: "HMAC", hash: "SHA-256" }, false, ["sign"]);
        const sig = await crypto.subtle.sign("HMAC", key, new TextEncoder().encode(m));
        const hex = bufToHex(new Uint8Array(sig));
        $("verifyOut").textContent = `digest=${hex}`;
      }
      function hexToBuf(hex) {
        const bytes = new Uint8Array(hex.length / 2);
        for (let i = 0; i < bytes.length; i++) bytes[i] = parseInt(hex.substr(i*2,2), 16);
        return bytes;
      }
      function bufToHex(buf) {
        return Array.from(buf).map(b => b.toString(16).padStart(2,'0')).join('');
      }

      // wire
      $("flipBtn").addEventListener("click", flip);
      $("regenClient").addEventListener("click", () => {
        state.clientSeed = randomClientSeed();
        save(); render();
      });
      $("reseedServer").addEventListener("click", reseedServer);
      $("verifyBtn").addEventListener("click", verifyExample);
      $("resetBal").addEventListener("click", () => {
        state.balance = 1000; save(); render();
      });

      load(); status();
      render();
    </script>
  </body>
</html>

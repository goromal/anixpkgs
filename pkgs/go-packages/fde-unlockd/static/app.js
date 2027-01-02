"use strict";
// Talks only to this early-boot server. The passphrase lives in the input
// field until submission and is cleared immediately; nothing is stored.
const $ = (id) => document.getElementById(id);
const stateText = {
  awaiting: "Waiting for the disk passphrase.",
  checking: "Checking a passphrase…",
  no_prompt: "No passphrase is being requested right now.",
};
let unlocked = false;

function show(msg, cls) {
  const r = $("result");
  r.textContent = msg;
  r.className = cls || "";
}

async function refresh() {
  if (unlocked) return;
  try {
    const res = await fetch("/api/status", { cache: "no-store" });
    const s = await res.json();
    $("host").textContent = s.host;
    document.title = "Unlock " + s.host;
    let text = stateText[s.state] || s.state;
    if (s.locked_out_seconds > 0) text += " Too many wrong passphrases; try again in " + s.locked_out_seconds + " s.";
    $("state").textContent = text;
    $("submit").disabled = s.state !== "awaiting" || s.locked_out_seconds > 0;
  } catch (e) {
    $("state").textContent = "Cannot reach the machine (it may have finished booting).";
    $("submit").disabled = true;
  }
}

$("form").addEventListener("submit", async (ev) => {
  ev.preventDefault();
  const pass = $("pass").value;
  $("pass").value = "";
  if (!pass) return;
  $("submit").disabled = true;
  show("Checking… this can take several seconds.");
  try {
    const res = await fetch("/api/unlock", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ passphrase: pass }),
      cache: "no-store",
    });
    const body = await res.json().catch(() => ({}));
    if (body.result === "accepted") {
      unlocked = true;
      show("Unlocked. The machine is booting; this page will stop responding.", "ok");
      $("state").textContent = "Unlocked.";
      return;
    }
    if (body.result === "rejected") show("Wrong passphrase. Try again when the prompt returns.", "bad");
    else if (body.result === "locked_out") show("Too many wrong passphrases. Try again in " + body.retry_after_seconds + " s.", "bad");
    else if (body.result === "unknown") show("No confirmation yet. Check the machine, then refresh.", "bad");
    else show(body.error || "Request failed (" + res.status + ").", "bad");
  } catch (e) {
    show("Connection lost. If the machine unlocked, it is now booting.", "bad");
  }
  refresh();
});

refresh();
setInterval(refresh, 2000);

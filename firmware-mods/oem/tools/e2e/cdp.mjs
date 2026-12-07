// Minimal CDP client for the phone's Chrome (adb forward tcp:9222 localabstract:chrome_devtools_remote).
// node cdp.mjs <url-substring|*> "<js expression>" -> JSON value of the expression in the newest matching tab. 20 s cap.
setTimeout(() => { console.log("CDP TIMEOUT"); process.exit(2); }, 20000);
const [, , match, expr] = process.argv;
const tabs = (await (await fetch("http://127.0.0.1:9222/json")).json()).filter(t => t.type === "page" && (match === "*" || t.url.includes(match)));
if (!tabs.length) { console.log("NO TAB matching", match); process.exit(1); }
const ws = new WebSocket(tabs[0].webSocketDebuggerUrl);
await new Promise((r, j) => { ws.onopen = r; ws.onerror = j; });
ws.onmessage = m => { const d = JSON.parse(m.data); if (d.id === 1) { console.log(JSON.stringify(d.result?.result?.value ?? d.result ?? d.error)); process.exit(0); } };
ws.send(JSON.stringify({ id: 1, method: "Runtime.evaluate", params: { expression: expr, returnByValue: true, awaitPromise: true } }));

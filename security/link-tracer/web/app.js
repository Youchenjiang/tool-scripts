"use strict";

const byId = (id) => document.getElementById(id);
const token = document.querySelector('meta[name="token"]').content;
let current = null; // the finished report on screen
let running = "";

async function call(path, data) {
  const reply = await fetch(path, {
    method: "POST",
    headers: { "Content-Type": "application/json", "X-Link-Tracer-Token": token },
    body: JSON.stringify(data),
  });
  const body = await reply.json();
  if (!reply.ok) throw new Error(body.error || "工具沒有回應。");
  return body;
}

function showError(message) {
  byId("error").textContent = message;
  byId("error").hidden = !message;
}

function setBusy(busy) {
  byId("go").disabled = busy;
  byId("offline").disabled = busy;
  byId("stop").hidden = !busy;
  byId("progress").hidden = !busy;
}

function showHops(hops) {
  byId("step").textContent = hops.length ? `正在看第 ${hops.length} 站` : "開始分析";
  const items = hops.map((host) => {
    const item = document.createElement("li");
    item.textContent = host;
    return item;
  });
  byId("hops").replaceChildren(...items);
}

async function analyse(offline) {
  showError("");
  byId("result").hidden = true;
  byId("note").textContent = "";
  setBusy(true);
  showHops([]);
  try {
    running = (await call("/api/start", { url: byId("url").value, offline })).id;
    for (;;) {
      const state = await call("/api/state", { id: running });
      showHops(state.hops);
      if (state.done) {
        if (state.error) throw new Error(state.error);
        showReport(state);
        return;
      }
      await new Promise((resolve) => setTimeout(resolve, 400));
    }
  } catch (error) {
    const lost = error instanceof TypeError;
    showError(lost ? "連不到工具。黑色視窗可能被關掉了，請重新打開工具。" : error.message);
  } finally {
    running = "";
    setBusy(false);
  }
}

function fitReport() {
  const frame = byId("report");
  const page = frame.contentDocument;
  if (page && page.documentElement) {
    frame.style.height = `${page.documentElement.scrollHeight}px`;
  }
}

function showReport(state) {
  current = state;
  byId("copy").hidden = state.domains.length === 0;
  byId("result").hidden = false;
  const frame = byId("report");
  frame.onload = () => {
    fitReport();
    // Opening a details section changes the height of the report.
    frame.contentDocument.addEventListener("toggle", fitReport, true);
    byId("result").scrollIntoView();
  };
  frame.srcdoc = state.report;
}

byId("form").addEventListener("submit", (event) => {
  event.preventDefault();
  analyse(false);
});
byId("offline").addEventListener("click", () => analyse(true));
byId("stop").addEventListener("click", () => {
  if (running) call("/api/stop", { id: running }).catch(() => {});
});
byId("url").addEventListener("keydown", (event) => {
  if (event.key === "Enter" && !event.shiftKey && !event.isComposing) {
    event.preventDefault();
    if (!running) analyse(false);
  }
});
byId("save").addEventListener("click", () => {
  const link = document.createElement("a");
  link.href = URL.createObjectURL(new Blob([current.report], { type: "text/html" }));
  link.download = current.filename;
  link.click();
  setTimeout(() => URL.revokeObjectURL(link.href), 10000);
  byId("note").textContent = `已存成 ${current.filename}，在瀏覽器的下載資料夾。`;
});
byId("copy").addEventListener("click", async () => {
  try {
    await navigator.clipboard.writeText(current.domains.join("\n"));
    byId("note").textContent = `已複製 ${current.domains.length} 個網域。`;
  } catch {
    byId("note").textContent = "瀏覽器不讓網頁複製，請直接在報告裡選取。";
  }
});
window.addEventListener("resize", fitReport);

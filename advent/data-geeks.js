// The personal GnoDev preview uses the same public views as the calendar.
export function setupDataGeeks(currentCalendar, read) {
  const $ = (id) => document.getElementById(id);
  const panel = $("data-geeks");
  const tbody = $("geek-doors");
  const status = $("geek-progress");
  let tableKey = "";
  let participantKey = "";

  function selectView() {
    const active = location.hash === "#data-geeks";
    panel.hidden = !active;
    $("calendar").hidden = active;
    $("leaderboard").hidden = active;
    for (const [tab, selected] of [[$("calendar-tab"), !active], [$("geeks-tab"), active]]) {
      if (selected) tab.setAttribute("aria-current", "page");
      else tab.removeAttribute("aria-current");
    }
    if (active) refresh();
  }

  function refresh() {
    if (panel.hidden) return;
    const calendar = currentCalendar();
    if (!calendar) {
      status.textContent = "Reading the ledger…";
      return;
    }
    const days = [...calendar.values()];
    const key = JSON.stringify(days.map(({ day, title, submitted, reviewed, solves }) => [day, title, submitted, reviewed, solves]));
    if (key !== tableKey) {
      tableKey = key;
      const totals = { guesses: 0, correct: 0, incorrect: 0, pending: 0 };
      tbody.replaceChildren(...days.map((d) => {
        const incorrect = d.reviewed - d.solves;
        const pending = d.submitted - d.reviewed;
        totals.guesses += d.submitted;
        totals.correct += d.solves;
        totals.incorrect += incorrect;
        totals.pending += pending;

        const row = document.createElement("tr");
        const title = document.createElement("th");
        title.scope = "row";
        const door = document.createElement("a");
        door.href = `#door-${d.day}`;
        door.textContent = `${String(d.day).padStart(2, "0")} · ${d.title}`;
        title.append(door);
        row.append(title);
        for (const n of [d.submitted, d.solves, incorrect, pending]) {
          const cell = document.createElement("td");
          cell.textContent = n;
          row.append(cell);
        }
        return row;
      }));
      for (const [name, value] of Object.entries(totals)) $(`geek-${name}`).textContent = value;
    }
    const candidate = JSON.stringify(days.map(({ day, submitted }) => [day, submitted]));
    if (candidate !== participantKey) countParticipants(days, candidate);
  }

  async function countParticipants(days, key) {
    participantKey = key;
    status.textContent = "Counting unique addresses…";
    const seen = new Set();
    try {
      for (const { day, submitted } of days) {
        for (let start = 1; start <= submitted;) {
          const page = await read(`Attempts(${day},${start})`);
          if (participantKey !== key) return;
          const rows = page.trimEnd().split("\n").filter(Boolean).slice(0, submitted - start + 1);
          if (!rows.length) throw new Error("Missing public seals");
          for (const row of rows) seen.add(row.split("\t")[1]);
          start += rows.length;
        }
      }
      $("geek-players").textContent = seen.size;
      status.textContent = "";
    } catch {
      if (participantKey !== key) return;
      participantKey = "";
      $("geek-players").textContent = "—";
      status.textContent = "Participant count unavailable. The tab will retry.";
    }
  }

  $("preview-tabs").hidden = false;
  window.addEventListener("hashchange", selectView);
  selectView();
  return { refresh };
}

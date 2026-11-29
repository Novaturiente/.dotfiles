// Clear button on each Mail card. The link goes to the mail-feed container
// (~/Automation/mcp-email/mail-notify), which empties that mailbox's list and redirects back here.
const MAIL_CARDS = { "Work Gmail": "work-gmail", "Work EEC": "work-eec", "Personal Gmail": "personal-gmail" };

function addClearButtons() {
  for (const [name, account] of Object.entries(MAIL_CARDS)) {
    const title = document.querySelector(`li.service[data-name="${name}"] .service-title`);
    if (!title || title.querySelector(".mail-clear")) continue;
    const link = document.createElement("a");
    link.className = "mail-clear";
    link.href = `/mail-action/clear/${account}`;
    link.textContent = "Clear";
    link.title = `Remove all ${name} items`;
    link.addEventListener("click", (e) => {
      e.stopPropagation();
      if (!confirm(`Clear all ${name} items?`)) e.preventDefault();
    });
    title.appendChild(link);
  }
}

function start() {
  addClearButtons();
  // Homepage renders cards client-side and re-renders them, so re-add when the DOM changes.
  new MutationObserver(addClearButtons).observe(document.body, { childList: true, subtree: true });
}

if (document.body) start();
else document.addEventListener("DOMContentLoaded", start);

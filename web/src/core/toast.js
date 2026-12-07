/**
 * Accessible toast notification helper for Commensys Demo Studio
 */
function showToast(message, type = "info", undoAction = null) {
  const container = document.getElementById("toast-region");
  if (!container) return;

  const toast = document.createElement("div");
  toast.setAttribute("role", "alert");
  toast.className =
    "pointer-events-auto flex items-center gap-3 rounded-lg border px-4 py-3 text-sm font-medium shadow-lg transition-all duration-300 transform translate-y-2 opacity-0";

  if (type === "error" || type === "p1") {
    toast.className += " bg-commensys-accent text-white border-commensys-accentHover";
  } else if (type === "success") {
    toast.className += " bg-[#0F5132] text-white border-[#146C43]";
  } else if (type === "warning") {
    toast.className += " bg-[#CA8A04] text-white border-[#A16207]";
  } else {
    toast.className += " bg-commensys-ink text-white border-zinc-700";
  }

  const undoHtml = undoAction
    ? `<button type="button" class="btn-undo-toast underline ml-2 font-bold cursor-pointer text-amber-200 hover:text-white text-xs select-none">Urungkan</button>`
    : "";

  toast.innerHTML = `
    <span class="inline-block h-2 w-2 rounded-full ${
      type === "error" ? "bg-white" : type === "success" ? "bg-emerald-300" : "bg-blue-300"
    }"></span>
    <span class="flex-1 toast-msg"></span>
    ${undoHtml}
  `;
  const msgEl = toast.querySelector(".toast-msg");
  if (msgEl) msgEl.textContent = String(message ?? "");

  if (undoAction) {
    const btnUndo = toast.querySelector(".btn-undo-toast");
    if (btnUndo) {
      btnUndo.onclick = (e) => {
        e.stopPropagation();
        undoAction();
        toast.remove();
      };
    }
  }

  container.appendChild(toast);

  // Trigger enter animation
  requestAnimationFrame(() => {
    toast.classList.remove("translate-y-2", "opacity-0");
    toast.classList.add("translate-y-0", "opacity-100");
  });

  // Auto remove after 8s for undo, 3.5s for normal
  const duration = undoAction ? 8000 : 3500;
  setTimeout(() => {
    toast.classList.remove("translate-y-0", "opacity-100");
    toast.classList.add("translate-y-2", "opacity-0");
    setTimeout(() => {
      toast.remove();
    }, 300);
  }, duration);
}

if (typeof window !== "undefined") {
  window.showToast = showToast;
}


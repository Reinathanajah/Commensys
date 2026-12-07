/** CAD Manual Triage Override Modal Dialog Renderer. */
function _modalEsc(v) {
  const fn = globalThis.escapeHtml || globalThis.CommensysSanitize?.escapeHtml;
  if (typeof fn === "function") return fn(v);
  return String(v ?? "").replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/"/g, "&quot;").replace(/'/g, "&#39;");
}

function renderTriageModal(inc) {
  const categories = ["Medis", "Kebakaran", "Kecelakaan", "Keamanan", "Fasilitas", "Lainnya"]
    .map((c) => `<option value="${c}" ${inc.category === c ? "selected" : ""}>${c}</option>`)
    .join("");
  return `
    <div class="fixed inset-0 z-[1200] bg-black/60 backdrop-blur-sm flex items-center justify-center p-4">
      <div class="w-full max-w-lg cad-navy-surface rounded-2xl border border-white/15 p-6 shadow-2xl space-y-4 animate-in fade-in zoom-in-95 font-['Inter',sans-serif]">
        <div class="flex items-center justify-between border-b border-white/10 pb-3">
          <h3 class="text-sm font-bold text-white flex items-center gap-2"><span>Koreksi Triase Manual Operator</span></h3>
          <button id="btn-close-modal" class="text-zinc-400 hover:text-white text-base font-bold cursor-pointer transition-colors p-1">✕</button>
        </div>
        <form id="triage-override-form" class="space-y-3.5 text-xs">
          <div>
            <label class="block text-zinc-400 mb-1.5 font-medium">Tiket Insiden</label>
            <input type="text" disabled value="${_modalEsc(formatTicketId(inc.id))} – ${_modalEsc(inc.title)}" class="w-full bg-[#0B1E3D] border border-white/15 rounded-lg px-3 py-2 text-xs text-zinc-200 font-semibold cursor-not-allowed select-none" />
          </div>
          <div class="grid grid-cols-2 gap-3.5">
            <div>
              <label class="block text-zinc-300 mb-1.5 font-medium">Tingkat Urgensi</label>
              <select id="modal-select-urgency" class="w-full bg-[#0B1E3D] border border-white/15 rounded-lg px-3 py-2 text-xs text-white font-medium focus:outline-none focus:border-blue-500 cursor-pointer">
                <option value="P1" ${inc.urgency === "P1" || inc.urgency === "Emergency" ? "selected" : ""}>Emergency</option>
                <option value="P2" ${inc.urgency === "P2" || inc.urgency === "Urgent" ? "selected" : ""}>Urgent</option>
                <option value="P3" ${inc.urgency === "P3" || inc.urgency === "Moderate" ? "selected" : ""}>Moderate</option>
                <option value="P4" ${inc.urgency === "P4" || inc.urgency === "Normal" ? "selected" : ""}>Normal</option>
              </select>
            </div>
            <div>
              <label class="block text-zinc-300 mb-1.5 font-medium">Kategori Insiden</label>
              <select id="modal-select-category" class="w-full bg-[#0B1E3D] border border-white/15 rounded-lg px-3 py-2 text-xs text-white font-medium focus:outline-none focus:border-blue-500 cursor-pointer">${categories}</select>
            </div>
          </div>
          <div>
            <label class="block text-zinc-300 mb-1.5 font-medium">Alasan Intervensi Manual (Wajib Audit Log) *</label>
            <textarea id="modal-input-reason" required rows="3" placeholder="Contoh: Saksi mata menambahkan informasi adanya korban pingsan..." class="w-full bg-[#0B1E3D] border border-white/15 rounded-lg p-3 text-xs text-white placeholder-zinc-500 font-['Inter',sans-serif] focus:outline-none focus:border-blue-500 leading-relaxed resize-none"></textarea>
          </div>
          <div class="flex justify-end gap-2.5 pt-3 border-t border-white/10">
            <button type="button" id="btn-cancel-modal" class="px-4 py-2 bg-[#1e293b] hover:bg-[#334155] text-zinc-200 rounded-lg text-xs font-semibold cursor-pointer transition-colors">Batal</button>
            <button type="submit" class="px-4 py-2 bg-white hover:bg-zinc-100 text-gray-900 font-bold rounded-lg text-xs shadow-sm cursor-pointer transition-colors active:scale-95">Simpan & Catat Audit</button>
          </div>
        </form>
      </div>
    </div>
  `;
}

if (typeof window !== "undefined") window.renderTriageModal = renderTriageModal;

export function createFakeBus(initial = []) {
  let incidents = [...initial];
  const emitted = [];
  return {
    getIncidents: () => [...incidents],
    getIncident: (id) => incidents.find((i) => i.id === id) || null,
    replaceIncidents: (next) => {
      incidents = [...next];
    },
    emit: (ev, data) => emitted.push({ ev, data }),
    emitted,
  };
}

export function installMockDocument(elementIds = []) {
  const prevDoc = globalThis.document;
  const registry = new Map();
  for (const id of elementIds) {
    registry.set(id, {
      id,
      value: "",
      tagName: id.startsWith("input-") ? "INPUT" : id.includes("select") ? "SELECT" : "BUTTON",
      onclick: null,
      onsubmit: null,
      focused: false,
      selected: false,
      focus() {
        this.focused = true;
      },
      select() {
        this.selected = true;
      },
    });
  }
  globalThis.document = {
    getElementById: (id) => registry.get(id) || null,
  };
  return {
    registry,
    restore() {
      if (prevDoc === undefined) delete globalThis.document;
      else globalThis.document = prevDoc;
    },
  };
}

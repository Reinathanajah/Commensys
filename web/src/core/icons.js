const _STROKE_ATTRS = 'viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"';

const _ICON_TEMPLATES = {
  X: (c) => `<svg class="${c}" ${_STROKE_ATTRS}><path d="M18 6 6 18"/><path d="m6 6 12 12"/></svg>`,
  Check: (c) => `<svg class="${c}" ${_STROKE_ATTRS}><path d="M20 6 9 17l-5-5"/></svg>`,
  Pencil: (c) => `<svg class="${c}" ${_STROKE_ATTRS}><path d="M17 3a2.85 2.83 0 1 1 4 4L7.5 20.5 2 22l1.5-5.5Z"/><path d="m15 5 4 4"/></svg>`,
  Trash2: (c) => `<svg class="${c}" ${_STROKE_ATTRS}><path d="M3 6h18"/><path d="M19 6v14c0 1-1 2-2 2H7c-1 0-2-1-2-2V6"/><path d="M8 6V4c0-1 1-2 2-2h4c1 0 2 1 2 2v2"/><line x1="10" x2="10" y1="11" y2="17"/><line x1="14" x2="14" y1="11" y2="17"/></svg>`,
  Trash2FilledRed: (c) => `<svg class="${c}" viewBox="0 0 24 24" fill="none" aria-hidden="true"><path d="M9 3.5A1.5 1.5 0 0 1 10.5 2h3A1.5 1.5 0 0 1 15 3.5V5h4.5a1 1 0 1 1 0 2h-15a1 1 0 1 1 0-2H9V3.5Z" fill="#dc2626"/><rect x="10.6" y="3.3" width="2.8" height="1.7" rx="0.5" fill="#ffffff"/><path d="M5.5 8.2h13l-.9 12.1A2 2 0 0 1 15.6 22H8.4a2 2 0 0 1-2-1.7L5.5 8.2Z" fill="#dc2626"/><rect x="9.3" y="11" width="1.7" height="7.5" rx="0.85" fill="#ffffff"/><rect x="13" y="11" width="1.7" height="7.5" rx="0.85" fill="#ffffff"/></svg>`,
  Recycle: (c) => `<svg class="${c}" ${_STROKE_ATTRS}><path d="M7 19H4.815a1.83 1.83 0 0 1-1.57-.881 1.785 1.785 0 0 1-.004-1.784L7.196 9.5"/><path d="M11 19h8.203a1.83 1.83 0 0 0 1.556-.89 1.784 1.784 0 0 0 0-1.775l-1.226-2.12"/><path d="m14 16 3 3 3-3"/><path d="M8.293 13.596 4.398 6.85a1.83 1.83 0 0 1-.004-1.784A1.83 1.83 0 0 1 5.964 4.18L10 4.17"/><path d="m10.5 7.5-2.5-4 2.5-4"/><path d="M15.707 10.404 19.602 17.15a1.83 1.83 0 0 0 .004 1.784 1.83 1.83 0 0 0 1.57.886H21"/><path d="m13.5 16.5 2.5 4-2.5 4"/></svg>`,
  Search: (c) => `<svg class="${c}" ${_STROKE_ATTRS}><circle cx="11" cy="11" r="8"/><path d="m21 21-4.3-4.3"/></svg>`,
  Mail: (c) => `<svg class="${c}" ${_STROKE_ATTRS}><rect width="20" height="16" x="2" y="4" rx="2"/><path d="m22 7-8.97 5.7a1.94 1.94 0 0 1-2.06 0L2 7"/></svg>`,
  CardBoxNavy: (c) => `<svg class="${c}" viewBox="0 0 24 24" fill="none" aria-hidden="true"><rect x="3" y="4" width="18" height="4.2" rx="1.2" fill="#0B1E3D"/><path d="M4.2 9.4h15.6v9.6a2 2 0 0 1-2 2H6.2a2 2 0 0 1-2-2V9.4Z" fill="#0B1E3D"/><rect x="8.8" y="12.5" width="6.4" height="2" rx="1" fill="#ffffff"/></svg>`,
  CardBoxWhite: (c) => `<svg class="${c}" viewBox="0 0 24 24" fill="none" aria-hidden="true"><rect x="3" y="4" width="18" height="4.2" rx="1.2" fill="#ffffff"/><path d="M4.2 9.4h15.6v9.6a2 2 0 0 1-2 2H6.2a2 2 0 0 1-2-2V9.4Z" fill="#ffffff"/><rect x="8.8" y="12.5" width="6.4" height="2" rx="1" fill="#0B1E3D"/></svg>`,
  MapPin: (c) => `<svg class="${c}" ${_STROKE_ATTRS}><path d="M20 10c0 6-8 12-8 12s-8-6-8-12a8 8 0 0 1 16 0Z"/><circle cx="12" cy="10" r="3"/></svg>`,
  MapPinFilled: (c) => `<svg class="${c}" viewBox="0 0 24 24" fill="currentColor" aria-hidden="true"><path d="M12 2a7 7 0 0 0-7 7c0 5.25 7 13 7 13s7-7.75 7-13a7 7 0 0 0-7-7zm0 9.5a2.5 2.5 0 1 1 0-5 2.5 2.5 0 0 1 0 5z"/></svg>`,
  User: (c) => `<svg class="${c}" ${_STROKE_ATTRS} aria-hidden="true"><path d="M19 21v-2a4 4 0 0 0-4-4H9a4 4 0 0 0-4 4v2"/><circle cx="12" cy="7" r="4"/></svg>`,
  Phone: (c) => `<svg class="${c}" ${_STROKE_ATTRS}><path d="M22 16.92v3a2 2 0 0 1-2.18 2 19.79 19.79 0 0 1-8.63-3.07 19.5 19.5 0 0 1-6-6 19.79 19.79 0 0 1-3.07-8.67A2 2 0 0 1 4.11 2h3a2 2 0 0 1 2 1.72 12.84 12.84 0 0 0 .7 2.81 2 2 0 0 1-.45 2.11L8.09 9.91a16 16 0 0 0 6 6l1.27-1.27a2 2 0 0 1 2.11-.45 12.84 12.84 0 0 0 2.81.7A2 2 0 0 1 22 16.92z"/></svg>`,
  PhoneFilledBlue: (c) => `<svg class="${c}" viewBox="0 0 24 24" fill="none" aria-hidden="true"><path d="M21.5 16.7v3a2 2 0 0 1-2.18 2 19.8 19.8 0 0 1-8.63-3.07 19.5 19.5 0 0 1-6-6A19.8 19.8 0 0 1 1.62 4 2 2 0 0 1 3.6 1.82h3a2 2 0 0 1 2 1.72c.13.96.36 1.9.7 2.81a2 2 0 0 1-.45 2.11L7.58 9.73a16 16 0 0 0 6 6l1.27-1.27a2 2 0 0 1 2.11-.45c.91.34 1.85.57 2.81.7a2 2 0 0 1 1.73 1.99Z" fill="#1d4ed8"/></svg>`,
  SmartphoneBlue: (c) => `<svg class="${c}" viewBox="0 0 24 24" fill="none" aria-hidden="true"><rect x="6" y="2" width="12" height="20" rx="2.6" fill="#1d4ed8"/><rect x="8.2" y="4.8" width="7.6" height="12.2" rx="0.9" fill="#ffffff"/><circle cx="12" cy="19.3" r="1.1" fill="#ffffff"/></svg>`,
  VideoFilledBlue: (c) => `<svg class="${c}" viewBox="0 0 24 24" fill="none" aria-hidden="true"><rect x="2" y="5.5" width="14.2" height="13" rx="2.4" fill="#1d4ed8"/><path d="M16.8 10.1 21.3 7.3a1 1 0 0 1 1.5.86v7.68a1 1 0 0 1-1.5.86l-4.5-2.8V10.1Z" fill="#1d4ed8"/></svg>`,
  ChatBubbleFilledBlue: (c) => `<svg class="${c}" viewBox="0 0 24 24" fill="none" aria-hidden="true"><path d="M4.5 4h15A2.5 2.5 0 0 1 22 6.5v9A2.5 2.5 0 0 1 19.5 18H9.2l-4.25 3.15A.75.75 0 0 1 3.75 20.5V18H4.5A2.5 2.5 0 0 1 2 15.5v-9A2.5 2.5 0 0 1 4.5 4Z" fill="#1d4ed8"/><rect x="6.8" y="8.2" width="10.4" height="1.7" rx="0.85" fill="#ffffff"/><rect x="6.8" y="11.8" width="7.2" height="1.7" rx="0.85" fill="#ffffff"/></svg>`,
  Play: (c) => `<svg class="${c}" viewBox="0 0 24 24" fill="currentColor" aria-hidden="true"><path d="M8 5.14v14l11-7-11-7Z"/></svg>`,
  Pause: (c) => `<svg class="${c}" viewBox="0 0 24 24" fill="currentColor" aria-hidden="true"><rect x="6" y="5" width="4" height="14" rx="1"/><rect x="14" y="5" width="4" height="14" rx="1"/></svg>`,
  ChevronUp: (c) => `<svg class="${c}" ${_STROKE_ATTRS}><path d="m18 15-6-6-6 6"/></svg>`,
  ChevronDown: (c) => `<svg class="${c}" ${_STROKE_ATTRS}><path d="m6 9 6 6 6-6"/></svg>`,
  ChevronLeft: (c) => `<svg class="${c}" ${_STROKE_ATTRS}><path d="m15 18-6-6 6-6"/></svg>`,
  ChevronRight: (c) => `<svg class="${c}" ${_STROKE_ATTRS}><path d="m9 18 6-6-6-6"/></svg>`,
};

const _DEFAULT_ICON = (c) => `<svg class="${c}" ${_STROKE_ATTRS}><circle cx="12" cy="12" r="10"/></svg>`;

function iconSvg(name, customClass = "w-4 h-4") {
  const render = _ICON_TEMPLATES[name] || _DEFAULT_ICON;
  return render(customClass);
}

if (typeof window !== "undefined") {
  window.iconSvg = iconSvg;
}


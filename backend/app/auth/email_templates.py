"""Plain-text and minimal bold/italic HTML email templates with inline Commensys shield mark."""

from __future__ import annotations

import base64
from functools import lru_cache
import html
from pathlib import Path

EMAIL_LOGO_CID = "commensys-logo"
_REPO_ROOT = Path(__file__).resolve().parents[3]
_LOGO_CANDIDATES = (
    _REPO_ROOT / "web" / "assets" / "commensys_email_logo.png",
    _REPO_ROOT / "web" / "assets" / "Logo_Gambar_crop.png",
    _REPO_ROOT / "assets" / "images" / "Logo_Gambar_crop.png",
)
_LOGO_HEADER_HTML = f'<p><img src="cid:{EMAIL_LOGO_CID}" alt="Commensys" width="40" height="45" /></p>'


@lru_cache(maxsize=1)
def load_email_logo_attachment() -> dict[str, str] | None:
    """Load the Commensys shield mark as a Resend inline CID attachment."""
    for path in _LOGO_CANDIDATES:
        if path.is_file():
            encoded = base64.b64encode(path.read_bytes()).decode("ascii")
            return {
                "filename": "commensys-logo.png",
                "content": encoded,
                "content_type": "image/png",
                "content_id": EMAIL_LOGO_CID,
            }
    return None


def build_otp_content(
    *,
    otp_code: str,
    purpose: str,
    username: str,
    ttl_seconds: int,
) -> tuple[str, str, str]:
    """Render plain-text and minimal bold/italic HTML OTP email with inline logo, no outer box."""
    minutes = max(1, round(ttl_seconds / 60))
    label = "login akun" if purpose == "login" else "verifikasi pendaftaran akun"
    title_label = "Login Akun" if purpose == "login" else "Verifikasi Pendaftaran"
    subject = f"Kode OTP {title_label} Commensys: {otp_code}"
    clean_user = username.strip() or "Pengguna Commensys"
    safe_user = html.escape(clean_user)
    safe_code = html.escape(otp_code)
    text_body = (
        f"Halo {clean_user},\n\n"
        f"Berikut kode OTP Commensys untuk {label} Anda: {otp_code}\n\n"
        f"Masukkan 6 digit kode ini di aplikasi Commensys untuk menyelesaikan {label}. "
        f"Kode berlaku selama {minutes} menit dan hanya dapat digunakan satu kali.\n\n"
        "Abaikan email ini jika Anda tidak merasa melakukan permintaan ini. "
        "Jangan bagikan kode ini kepada siapa pun.\n\n"
        "Commensys Security (commensys.my.id)"
    )
    html_body = (
        f"{_LOGO_HEADER_HTML}"
        f"<p>Halo <strong>{safe_user}</strong>,</p>"
        f"<p>Berikut kode OTP Commensys untuk <em>{html.escape(label)}</em> Anda: "
        f"<strong>{safe_code}</strong></p>"
        f"<p>Masukkan 6 digit kode ini di aplikasi Commensys untuk menyelesaikan {html.escape(label)}. "
        f"Kode berlaku selama <strong>{minutes} menit</strong> dan hanya dapat digunakan satu kali.</p>"
        "<p><em>Abaikan email ini jika Anda tidak merasa melakukan permintaan ini. "
        "Jangan bagikan kode ini kepada siapa pun.</em></p>"
        "<p><em>Commensys Security (commensys.my.id)</em></p>"
    )
    return subject, text_body, html_body


def build_password_reset_magic_link_content(
    *,
    magic_link: str,
    username: str,
    ttl_seconds: int,
) -> tuple[str, str, str]:
    """Render plain/bold/italic magic-link-only password reset email with inline logo, no outer box."""
    minutes = max(1, round(ttl_seconds / 60))
    clean_user = username.strip() or "Pengguna Commensys"
    safe_user = html.escape(clean_user)
    safe_link = html.escape(magic_link, quote=True)
    subject = "Link Pemulihan Kata Sandi Commensys"
    text_body = (
        f"Halo {clean_user},\n\n"
        "Kami menerima permintaan pemulihan kata sandi untuk akun Commensys Anda.\n\n"
        f"Buka tautan berikut untuk memilih kata sandi baru: {magic_link}\n\n"
        f"Tautan ini berlaku selama {minutes} menit dan hanya dapat digunakan satu kali.\n\n"
        "Abaikan email ini jika Anda tidak merasa meminta pemulihan kata sandi. "
        "Jangan bagikan tautan ini kepada siapa pun.\n\n"
        "Commensys Security (commensys.my.id)"
    )
    html_body = (
        f"{_LOGO_HEADER_HTML}"
        f"<p>Halo <strong>{safe_user}</strong>,</p>"
        "<p>Kami menerima permintaan <em>pemulihan kata sandi</em> untuk akun Commensys Anda.</p>"
        f'<p>Buka tautan berikut untuk memilih kata sandi baru: <a href="{safe_link}"><strong>{safe_link}</strong></a></p>'
        f"<p>Tautan ini berlaku selama <strong>{minutes} menit</strong> dan hanya dapat digunakan satu kali.</p>"
        "<p><em>Abaikan email ini jika Anda tidak merasa meminta pemulihan kata sandi. "
        "Jangan bagikan tautan ini kepada siapa pun.</em></p>"
        "<p><em>Commensys Security (commensys.my.id)</em></p>"
    )
    return subject, text_body, html_body


def build_account_deleted_content(
    *,
    username: str,
    deleted_by_admin: bool,
) -> tuple[str, str, str]:
    """Render account deletion/suspension email with inline logo, bold actor, and bold red cooldown."""
    clean_user = username.strip() or "Pengguna Commensys"
    safe_user = html.escape(clean_user)
    if deleted_by_admin:
        subject = "Pemberitahuan Penghapusan Akun Commensys oleh Admin"
        actor_plain = "oleh Administrator Commensys"
        actor_html = "<strong>oleh Administrator Commensys</strong>"
        action_plain = "dihapus dan disuspend"
        action_html = "<em>dihapus dan disuspend</em>"
        cooldown_plain = "Alamat email yang sama diblokir untuk pendaftaran kembali selamanya (permanen)."
        cooldown_html = (
            '<p><strong style="color:#B42318;">'
            "Alamat email yang sama diblokir untuk pendaftaran kembali selamanya (permanen)."
            "</strong></p>"
        )
    else:
        subject = "Pemberitahuan Penghapusan Akun Commensys"
        actor_plain = "atas permintaan Anda sendiri"
        actor_html = "<strong>atas permintaan Anda sendiri</strong>"
        action_plain = "dihapus"
        action_html = "<em>dihapus</em>"
        cooldown_plain = (
            "Alamat email yang sama tidak dapat digunakan untuk mendaftar kembali selama 7 hari "
            "sejak penghapusan akun ini."
        )
        cooldown_html = (
            '<p><strong style="color:#B42318;">'
            "Alamat email yang sama tidak dapat digunakan untuk mendaftar kembali selama 7 hari "
            "sejak penghapusan akun ini."
            "</strong></p>"
        )
    text_body = (
        f"Halo {clean_user},\n\n"
        f"Akun Commensys Anda telah {action_plain} {actor_plain}.\n\n"
        f"{cooldown_plain}\n\n"
        "Seluruh sesi login aktif pada akun ini telah dicabut.\n\n"
        "Commensys Security (commensys.my.id)"
    )
    html_body = (
        f"{_LOGO_HEADER_HTML}"
        f"<p>Halo <strong>{safe_user}</strong>,</p>"
        f"<p>Akun Commensys Anda telah {action_html} {actor_html}.</p>"
        f"{cooldown_html}"
        "<p><em>Seluruh sesi login aktif pada akun ini telah dicabut.</em></p>"
        "<p><em>Commensys Security (commensys.my.id)</em></p>"
    )
    return subject, text_body, html_body

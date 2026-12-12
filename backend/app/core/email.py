import base64
import html
import json
from email.message import EmailMessage
from email.utils import formataddr
from urllib.error import HTTPError, URLError
from urllib.parse import urlencode
from urllib.request import Request, urlopen

from app.core.config import settings

_TOKEN_URL = "https://oauth2.googleapis.com/token"
_SEND_URL = "https://gmail.googleapis.com/gmail/v1/users/me/messages/send"
_TIMEOUT_SECONDS = 20


def _build_verification_message(address: str, name: str, code: str) -> EmailMessage:
    safe_name = html.escape(name)
    safe_code = html.escape(code)
    message = EmailMessage()
    message["Subject"] = "Your MxM Management verification code"
    message["From"] = formataddr(
        ("MxM Fleet Management", settings.email_from_address)
    )
    message["Reply-To"] = settings.email_from_address
    message["To"] = address
    message["X-Auto-Response-Suppress"] = "All"
    message.set_content(
        f"MxM MANAGEMENT\n\n"
        f"Hello {name},\n\n"
        "Use this one-time code to verify your email address and finish setting up "
        "your MxM Management account:\n\n"
        f"    {code}\n\n"
        "This code expires in 15 minutes. Enter it in the MxM Management app.\n\n"
        "If you did not create an account, you can ignore this email. For your "
        "security, never share this code with anyone.\n\n"
        "MxM Fleet Management\n"
    )
    message.add_alternative(
        f"""<!doctype html>
<html lang="en">
  <head>
    <meta charset="utf-8">
    <meta name="viewport" content="width=device-width, initial-scale=1">
    <title>Your MxM verification code</title>
  </head>
  <body style="margin:0;padding:0;background:#f3f4f0;font-family:Arial,Helvetica,sans-serif;color:#20231b;">
    <table role="presentation" width="100%" cellspacing="0" cellpadding="0" style="background:#f3f4f0;padding:32px 12px;">
      <tr><td align="center">
        <table role="presentation" width="100%" cellspacing="0" cellpadding="0" style="max-width:560px;background:#ffffff;border:1px solid #e4e7dc;border-radius:14px;overflow:hidden;">
          <tr><td style="background:#171a12;padding:24px 30px;border-bottom:5px solid #9dbb2e;">
            <div style="font-size:12px;letter-spacing:2px;font-weight:bold;color:#b9d65b;">MXM FLEET MANAGEMENT</div>
            <div style="font-size:22px;font-weight:bold;color:#ffffff;margin-top:8px;">Verify your email</div>
          </td></tr>
          <tr><td style="padding:30px;">
            <p style="font-size:16px;line-height:1.6;margin:0 0 14px;">Hello {safe_name},</p>
            <p style="font-size:15px;line-height:1.65;color:#4c5045;margin:0 0 22px;">Enter this one-time code in the MxM Management app to verify your email address and finish setting up your account.</p>
            <div style="background:#f6f8ef;border:1px solid #dfe8c4;border-radius:10px;padding:20px;text-align:center;">
              <div style="font-size:11px;font-weight:bold;letter-spacing:1.5px;color:#62684f;margin-bottom:10px;">YOUR VERIFICATION CODE</div>
              <div style="font-family:Consolas,'Courier New',monospace;font-size:32px;font-weight:bold;letter-spacing:8px;color:#20231b;">{safe_code}</div>
            </div>
            <p style="font-size:14px;line-height:1.6;color:#4c5045;margin:20px 0 0;">This code expires in <strong>15 minutes</strong>.</p>
            <p style="font-size:13px;line-height:1.6;color:#686d60;margin:18px 0 0;">If you did not create an account, you can ignore this email. For your security, never share this code with anyone.</p>
          </td></tr>
          <tr><td style="padding:18px 30px;background:#fafbf8;border-top:1px solid #eceee7;color:#777c70;font-size:12px;line-height:1.6;">
            MxM Fleet Management<br>Automated account security message
          </td></tr>
        </table>
      </td></tr>
    </table>
  </body>
</html>""",
        subtype="html",
    )
    return message


def _google_access_token() -> str:
    if not all(
        (
            settings.google_oauth_client_id,
            settings.google_oauth_client_secret,
            settings.google_oauth_refresh_token,
        )
    ):
        raise RuntimeError("Gmail API OAuth credentials are not configured.")

    body = urlencode(
        {
            "client_id": settings.google_oauth_client_id,
            "client_secret": settings.google_oauth_client_secret,
            "refresh_token": settings.google_oauth_refresh_token,
            "grant_type": "refresh_token",
        }
    ).encode()
    request = Request(
        _TOKEN_URL,
        data=body,
        headers={"Content-Type": "application/x-www-form-urlencoded"},
        method="POST",
    )
    try:
        with urlopen(request, timeout=_TIMEOUT_SECONDS) as response:
            token_data = json.loads(response.read())
    except (HTTPError, URLError, TimeoutError) as error:
        raise RuntimeError("Google OAuth could not authorize Gmail sending.") from error
    access_token = token_data.get("access_token")
    if not isinstance(access_token, str) or not access_token:
        raise RuntimeError("Google OAuth did not return an access token.")
    return access_token


def send_verification_code(address: str, name: str, code: str) -> None:
    message = _build_verification_message(address, name, code)
    raw_message = base64.urlsafe_b64encode(message.as_bytes()).decode().rstrip("=")
    body = json.dumps({"raw": raw_message}).encode()
    request = Request(
        _SEND_URL,
        data=body,
        headers={
            "Authorization": f"Bearer {_google_access_token()}",
            "Content-Type": "application/json",
        },
        method="POST",
    )
    try:
        with urlopen(request, timeout=_TIMEOUT_SECONDS) as response:
            if not 200 <= response.status < 300:
                raise RuntimeError("Gmail API did not accept the verification email.")
    except (HTTPError, URLError, TimeoutError) as error:
        raise RuntimeError("Gmail API could not send the verification email.") from error

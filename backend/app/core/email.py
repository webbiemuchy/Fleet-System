import smtplib
from email.message import EmailMessage

from app.core.config import settings


def send_verification_code(address: str, name: str, code: str) -> None:
    if not all((settings.smtp_host, settings.smtp_from_email)):
        raise RuntimeError("Email delivery is not configured.")

    message = EmailMessage()
    message["Subject"] = "Verify your MxM Management account"
    message["From"] = settings.smtp_from_email
    message["To"] = address
    message.set_content(
        f"Hello {name},\n\nYour MxM verification code is {code}. "
        "It expires in 15 minutes. If you did not request this, you can ignore this email.\n"
    )

    with smtplib.SMTP(settings.smtp_host, settings.smtp_port, timeout=20) as client:
        client.ehlo()
        if settings.smtp_starttls:
            client.starttls()
            client.ehlo()
        if settings.smtp_username:
            client.login(settings.smtp_username, settings.smtp_password)
        client.send_message(message)

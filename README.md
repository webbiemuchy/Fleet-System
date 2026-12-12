# MxM Fleet

MxM is an Android fleet-management app built with Flutter and a FastAPI backend. The Flutter client is in `mobile/`; the backend and PostgreSQL run with Docker Compose.

Vehicle and driver records are managed in the Android app. Driver agreements schedule weekly or monthly payment obligations. Owners record payments they have already received directly from drivers, including partial payments and notes.

MxM stores data in the backend API and PostgreSQL; it does not use sample records as a fallback. The Flutter app follows the MxM Management mobile operations design, with a responsive phone frame on wide screens, sign-in, fleet and driver profiles, dashboard, finance, service, reports, alerts, settings, offline queueing and driver/vehicle photos. The app includes vehicles, drivers and assignments, payments, expenses, maintenance, document metadata, reminders and vehicle performance reports. Agreements can be weekly or monthly. Payments are recorded manually after the owner has received them; MxM does not collect, transfer or process money.

Vehicle documents currently store metadata and an optional file reference. The app does not upload document files.
The previous React client is no longer included in the Docker deployment.

## Photo and offline data storage

Vehicle and driver profile photos are resized JPEG data URIs stored in the
PostgreSQL `photo_data` text columns; they are not saved to an upload folder or
object-storage service. With the local Docker Compose setup, PostgreSQL data
lives in the `postgres_data` volume. Back up that database/volume to retain
photos.

The mobile app caches responses and queued changes in its local SQLite
database. Data already loaded while online can be viewed offline, and
create/update/delete operations are queued for sync when the API is reachable.
Queued changes require a valid signed-in session to sync; if the session has
expired, cached data remains available and the user must sign in again before
sync resumes. The web target uses browser local storage for its offline cache.

## Run the backend

```bash
docker compose up --build
```

- API documentation: http://localhost:8000/docs
- PostgreSQL: localhost:5432

## Free public test deployment

For a free test deployment, use a Render Free Web Service for the API and a
Supabase Free project for PostgreSQL. Render spins down an idle free web
service after 15 minutes; the first request after that can take about a minute.
Supabase Free databases have limited storage and may pause after a week of
inactivity. Check the providers' current limits before deploying.

1. Create a Supabase project and open **Connect** to copy its PostgreSQL
   connection string. Use the session pooler connection if the direct host is
   not reachable from Render.
2. In Render, create a Blueprint from this repository and use the included
   `render.yaml`. Set `DATABASE_URL` to the Supabase connection string when
   prompted. The app accepts standard `postgres://` and `postgresql://` URLs
   and uses the installed psycopg driver.
3. Render runs `alembic upgrade head` before starting the API and checks
   `/health`. The new database starts empty; local database records are not
   copied automatically.
4. Build the Android app with the deployed Render URL:

   ```powershell
   cd mobile
   flutter build apk --release --dart-define=API_BASE_URL=https://your-api.onrender.com
   ```

Anyone can register from the app; each new account creates a separate fleet
workspace and signs in immediately. Email verification is temporarily disabled
for account registration and login while the app is being tested. Workspace
admins can still invite team members, who receive a verification email before
setting their password. Verification mail is sent through the Gmail API from
`mxmfleetmanagement@gmail.com`. Configure `GOOGLE_OAUTH_CLIENT_ID`,
`GOOGLE_OAUTH_CLIENT_SECRET`, and `GOOGLE_OAUTH_REFRESH_TOKEN` on Render after
authorizing the Gmail API `gmail.send` scope for that account. Keep the client
secret and refresh token in Render secrets, not source control. Create a Google
Cloud project, enable Gmail API, and authorize only the `gmail.send` scope for
the sender account. Obtain a refresh token for offline use and put all three
OAuth values in the Render environment. The [Gmail API sending guide](https://developers.google.com/workspace/gmail/api/guides/sending)
describes the message format and send endpoint. The initial rollout migration
intentionally clears all existing user accounts and fleet records so the
deployment starts clean.

Set a unique,
random `JWT_SECRET` of at least 32 characters in production; Render prompts for
this secret. Never use the local development fallback in a public deployment.
Passwords must be at least 12 characters. An administrator can invite
additional users through the app's **Workspace team** page or
`POST /api/v1/auth/users`.
Do not put database credentials or account passwords in the Flutter app or in
source control.

The Flutter client includes a web target for review and desktop use. Run it
locally against the API with:

```powershell
cd mobile
flutter run -d chrome --web-port 5000 --dart-define=API_BASE_URL=http://localhost:8000
```

Set `CORS_ORIGINS` on the API to include the exact web origin when it differs
from the local defaults.

## Run the Android app

Install the Flutter SDK and Android Studio/Android SDK, then run the app:

```powershell
cd mobile
flutter pub get
flutter run
```

The Android platform files are already included in the project. If Flutter cannot find the Android SDK, install Android Studio and its Android SDK tools, then run `flutter doctor --android-licenses` and `flutter doctor`.

The app defaults to `http://192.168.88.34:8000`, the current Wi-Fi address shown by `ipconfig` on this development machine. The backend must be running with Docker Compose, and the phone must be on the same Wi-Fi network as the PC. If the PC's address changes, update it at run time with the computer's current Wi-Fi IPv4 address:

```powershell
flutter run --dart-define=API_BASE_URL=http://192.168.88.34:8000
```

Use `http://10.0.2.2:8000` for the standard Android emulator, or replace the example with the computer's current LAN IP. Build a release APK with:

```powershell
flutter build apk --release --dart-define=API_BASE_URL=http://192.168.1.10:8000
```

## Backend development

```powershell
cd backend
python -m venv .venv
.venv\Scripts\activate
pip install -r requirements.txt
alembic upgrade head
uvicorn app.main:app --reload
```

The local backend commands require PostgreSQL to be running with the connection settings in `backend/app/core/config.py`. Docker Compose applies database migrations automatically before starting the API.

Run the backend tests with:

```powershell
cd backend
pip install -r requirements-dev.txt
pytest
```

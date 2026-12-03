# MxM Fleet

MxM is an Android fleet-management app built with Flutter and a FastAPI backend. The Flutter client is in `mobile/`; the backend and PostgreSQL run with Docker Compose.

Vehicle and driver records are managed in the Android app. Driver agreements schedule weekly or monthly payment obligations. Owners record payments they have already received directly from drivers, including partial payments and notes.

MxM stores data in the backend API and PostgreSQL; it does not use sample records as a fallback. The dashboard and app navigation follow the MxM dark navy and gold design. The app includes vehicles, drivers and assignments, payments, expenses, maintenance, document metadata, reminders and vehicle performance reports. Agreements can be weekly or monthly. Payments are recorded manually after the owner has received them; MxM does not collect, transfer or process money.

Vehicle documents currently store metadata and an optional file reference. The app does not upload document files.
The previous React client is no longer included in the Docker deployment.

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

This backend currently has no authentication. Anyone who can reach the API can
read and change its data, so use only disposable test data until authentication
and authorization are added. Do not put database credentials in the Flutter
app or in source control.

## Run the Android app

Install the Flutter SDK and Android Studio/Android SDK, then run the app:

```powershell
cd mobile
flutter pub get
flutter run
```

The Android platform files are already included in the project. If Flutter cannot find the Android SDK, install Android Studio and its Android SDK tools, then run `flutter doctor --android-licenses` and `flutter doctor`.

The app defaults to `http://192.168.137.1:8000`, the Windows mobile hotspot address shown by `ipconfig` on this development machine. The backend must be running with Docker Compose, and the phone must be connected to the PC hotspot. For an Android emulator or a different network, provide the appropriate host address:

```powershell
flutter run --dart-define=API_BASE_URL=http://192.168.1.10:8000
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

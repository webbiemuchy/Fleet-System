from datetime import date, timedelta


def test_vehicle_crud_search_and_status_filter(client):
    created = client.post(
        "/api/v1/vehicles",
        json={
            "registration": " ab-123 ",
            "make": "Toyota",
            "model": "Hilux",
            "year": 2022,
            "odometer_km": 12500,
        },
    )

    assert created.status_code == 201
    vehicle = created.json()
    assert vehicle["registration"] == "AB-123"
    assert vehicle["status"] == "active"

    maintenance = client.post(
        "/api/v1/vehicles",
        json={
            "registration": "cd-456",
            "make": "Isuzu",
            "model": "D-Max",
            "year": 2021,
            "status": "maintenance",
        },
    )
    assert maintenance.status_code == 201

    assert len(client.get("/api/v1/vehicles?search=hilux").json()) == 1
    assert len(client.get("/api/v1/vehicles?status=maintenance").json()) == 1

    updated = client.patch(
        f"/api/v1/vehicles/{vehicle['id']}",
        json={"status": "inactive", "odometer_km": 13000},
    )
    assert updated.status_code == 200
    assert updated.json()["status"] == "inactive"
    assert updated.json()["odometer_km"] == 13000

    assert client.get(f"/api/v1/vehicles/{vehicle['id']}").status_code == 200
    assert client.delete(f"/api/v1/vehicles/{vehicle['id']}").status_code == 204
    archived = client.get(f"/api/v1/vehicles/{vehicle['id']}")
    assert archived.status_code == 404


def test_vehicle_validation_and_duplicate_registration(client):
    payload = {
        "registration": "fleet-1",
        "make": "Ford",
        "model": "Ranger",
        "year": 2020,
    }
    assert client.post("/api/v1/vehicles", json=payload).status_code == 201

    duplicate = {**payload, "registration": "FLEET-1"}
    assert client.post("/api/v1/vehicles", json=duplicate).status_code == 409

    invalid = {**payload, "registration": "fleet-2", "odometer_km": -1}
    assert client.post("/api/v1/vehicles", json=invalid).status_code == 422
    assert client.patch("/api/v1/vehicles/1", json={}).status_code == 422


def test_vehicle_not_found(client):
    assert client.get("/api/v1/vehicles/999").status_code == 404
    assert client.patch("/api/v1/vehicles/999", json={"status": "active"}).status_code == 404
    assert client.delete("/api/v1/vehicles/999").status_code == 404


def test_vehicle_and_driver_photos_persist_and_reject_oversized_data(client):
    photo = "data:image/jpeg;base64,ZmFrZS1pbWFnZQ=="
    replacement = "data:image/png;base64,cG5nLWltYWdl"
    vehicle = client.post(
        "/api/v1/vehicles",
        json={
            "registration": "PHOTO-1",
            "make": "Toyota",
            "model": "Hilux",
            "year": 2022,
            "photo_data": photo,
        },
    )
    assert vehicle.status_code == 201
    vehicle_id = vehicle.json()["id"]
    assert client.get(f"/api/v1/vehicles/{vehicle_id}").json()["photo_data"] == photo

    unchanged = client.patch(
        f"/api/v1/vehicles/{vehicle_id}", json={"status": "maintenance"}
    )
    assert unchanged.json()["photo_data"] == photo
    client.patch(f"/api/v1/vehicles/{vehicle_id}", json={"status": "active"})
    updated = client.patch(
        f"/api/v1/vehicles/{vehicle_id}", json={"photo_data": replacement}
    )
    assert updated.json()["photo_data"] == replacement

    driver = client.post(
        "/api/v1/drivers",
        json={
            "name": "Photo Driver",
            "vehicle_id": vehicle_id,
            "payment_amount": "100.00",
            "payment_frequency": "weekly",
            "first_due_date": date.today().isoformat(),
            "photo_data": photo,
        },
    )
    assert driver.status_code == 201
    driver_id = driver.json()["id"]
    assert client.get(f"/api/v1/drivers/{driver_id}").json()["photo_data"] == photo
    changed = client.patch(
        f"/api/v1/drivers/{driver_id}", json={"photo_data": replacement}
    )
    assert changed.json()["photo_data"] == replacement
    assert client.get("/api/v1/drivers").json()[0]["photo_data"] == replacement

    too_large = client.post(
        "/api/v1/vehicles",
        json={
            "registration": "PHOTO-2",
            "make": "Toyota",
            "model": "Hilux",
            "year": 2022,
            "photo_data": "data:image/jpeg;base64," + "A" * 700_000,
        },
    )
    assert too_large.status_code == 422


def test_driver_agreement_generates_obligations_and_partial_payments(client):
    vehicle = client.post("/api/v1/vehicles", json={
        "registration": "PAY-150", "make": "Toyota", "model": "Hilux", "year": 2022,
    }).json()
    driver_response = client.post(
        "/api/v1/drivers",
        json={
            "name": "Alex Driver",
            "phone": "",
            "vehicle_id": vehicle["id"],
            "payment_amount": "150.00",
            "payment_frequency": "weekly",
            "first_due_date": (date.today() - timedelta(days=7)).isoformat(),
        },
    )
    assert driver_response.status_code == 201
    driver = driver_response.json()

    obligations = client.get(f"/api/v1/payments?driver_id={driver['id']}").json()
    assert len(obligations) >= 5
    first = next(
        item
        for item in obligations
        if item["due_date"] == (date.today() - timedelta(days=7)).isoformat()
    )
    assert first["status"] == "overdue"
    assert first["expected_amount"] == "150.00"
    assert first["outstanding_amount"] == "150.00"

    recorded = client.post(
        "/api/v1/payments",
        json={
            "obligation_id": first["id"],
            "amount_received": "100.00",
            "payment_date": date.today().isoformat(),
            "note": "Cash received",
        },
    )
    assert recorded.status_code == 201
    payment = recorded.json()
    assert payment["amount_received"] == "100.00"
    assert payment["note"] == "Cash received"
    assert payment["confirmed_at"]

    updated = client.get(f"/api/v1/payments?driver_id={driver['id']}").json()
    first_updated = next(item for item in updated if item["id"] == first["id"])
    assert first_updated["status"] == "partially_paid"
    assert first_updated["outstanding_amount"] == "50.00"
    assert len(first_updated["payments"]) == 1

    remaining = client.post(
        "/api/v1/payments",
        json={
            "obligation_id": first["id"],
            "amount_received": "50.00",
            "payment_date": date.today().isoformat(),
        },
    )
    assert remaining.status_code == 201

    paid = client.get(f"/api/v1/payments?driver_id={driver['id']}").json()
    first_paid = next(item for item in paid if item["id"] == first["id"])
    assert first_paid["status"] == "paid"
    assert first_paid["outstanding_amount"] == "0.00"
    assert len(first_paid["payments"]) == 2

    overpayment = client.post(
        "/api/v1/payments",
        json={
            "obligation_id": first["id"],
            "amount_received": "1.00",
            "payment_date": date.today().isoformat(),
        },
    )
    assert overpayment.status_code == 409


def test_driver_requires_existing_vehicle_and_payment_amount_is_validated(client):
    invalid_vehicle = client.post(
        "/api/v1/drivers",
        json={
            "name": "Alex Driver",
            "vehicle_id": 404,
            "payment_amount": "150.00",
            "payment_frequency": "weekly",
            "first_due_date": date.today().isoformat(),
        },
    )
    assert invalid_vehicle.status_code == 404

    invalid_amount = client.post(
        "/api/v1/drivers",
        json={
            "name": "Alex Driver",
            "payment_amount": "0",
            "payment_frequency": "weekly",
            "first_due_date": date.today().isoformat(),
        },
    )
    assert invalid_amount.status_code == 422


def test_assignment_history_and_driver_expense_responsibility(client):
    vehicle = client.post("/api/v1/vehicles", json={
        "registration": "HIST-1", "make": "Toyota", "model": "Noah", "year": 2022,
    }).json()
    first = client.post("/api/v1/drivers", json={
        "name": "First Driver", "vehicle_id": vehicle["id"],
        "payment_amount": "100", "payment_frequency": "weekly",
        "first_due_date": date.today().isoformat(),
    }).json()
    second_vehicle = client.post("/api/v1/vehicles", json={
        "registration": "HIST-2", "make": "Toyota", "model": "Noah", "year": 2022,
    }).json()
    second = client.post("/api/v1/drivers", json={
        "name": "Second Driver", "vehicle_id": second_vehicle["id"], "payment_amount": "120", "payment_frequency": "weekly",
        "first_due_date": date.today().isoformat(),
    }).json()
    assigned = client.post(f"/api/v1/drivers/{second['id']}/assignments", json={
        "vehicle_id": vehicle["id"], "start_date": date.today().isoformat(),
    })
    assert assigned.status_code == 201
    history = client.get(f"/api/v1/drivers/{first['id']}/assignments").json()
    assert len(history) == 1
    assert history[0]["end_date"] == date.today().isoformat()

    invalid_driver_expense = client.post("/api/v1/expenses", json={
        "description": "Fuel", "category": "fuel", "amount": "50",
        "expense_date": date.today().isoformat(), "vehicle_id": vehicle["id"],
        "responsible_party": "driver",
    })
    assert invalid_driver_expense.status_code == 422
    expense = client.post("/api/v1/expenses", json={
        "description": "Traffic fine", "category": "fine", "amount": "250",
        "expense_date": date.today().isoformat(), "vehicle_id": vehicle["id"],
        "driver_id": second["id"], "responsible_party": "driver", "payment_status": "unpaid",
    })
    assert expense.status_code == 201
    assert expense.json()["driver_name"] == "Second Driver"
    assert expense.json()["responsible_party"] == "driver"


def test_maintenance_documents_reminders_and_analytics(client):
    vehicle = client.post("/api/v1/vehicles", json={
        "registration": "ANALYTICS-1", "make": "Honda", "model": "Fit", "year": 2021,
    }).json()
    service = client.post("/api/v1/maintenance", json={
        "vehicle_id": vehicle["id"], "category": "service", "description": "Oil and filter",
        "next_service_date": (date.today() + timedelta(days=14)).isoformat(),
        "next_service_mileage_km": 50000, "estimated_cost": "600",
    })
    assert service.status_code == 201
    assert client.get("/api/v1/reminders").status_code == 200
    service_id = service.json()["id"]
    completed = client.patch(f"/api/v1/maintenance/{service_id}", json={
        "status": "completed", "service_date": date.today().isoformat(), "actual_cost": "550",
    })
    assert completed.status_code == 200
    expenses = client.get("/api/v1/expenses").json()
    assert any(item["maintenance_id"] == service_id and item["amount"] == "550.00" for item in expenses)

    document = client.post("/api/v1/documents", json={
        "vehicle_id": vehicle["id"], "name": "Licence disc",
        "expiry_date": (date.today() + timedelta(days=20)).isoformat(),
    })
    assert document.status_code == 201
    reminder = client.get("/api/v1/reminders?status=overdue").json()
    assert any(item["document_id"] == document.json()["id"] for item in reminder)

    start = (date.today() - timedelta(days=1)).isoformat()
    end = (date.today() + timedelta(days=1)).isoformat()
    summary = client.get(f"/api/v1/analytics/dashboard?start_date={start}&end_date={end}")
    assert summary.status_code == 200
    assert float(summary.json()["maintenance_expenses"]) == 550.0
    performance = client.get(f"/api/v1/analytics/vehicles?start_date={start}&end_date={end}")
    assert performance.status_code == 200
    row = next(item for item in performance.json() if item["vehicle_id"] == vehicle["id"])
    assert float(row["maintenance_expenses"]) == 550.0


def test_driver_delete_excludes_projections_and_retains_financial_history(client):
    today = date.today().isoformat()
    vehicle = client.post("/api/v1/vehicles", json={
        "registration": "DRIVER-DELETE-1", "make": "Toyota", "model": "Noah", "year": 2022,
    }).json()
    driver = client.post("/api/v1/drivers", json={
        "name": "Deleted Driver", "vehicle_id": vehicle["id"],
        "payment_amount": "100", "payment_frequency": "weekly",
        "first_due_date": today,
    }).json()
    expense = client.post("/api/v1/expenses", json={
        "description": "Historical fuel", "category": "fuel", "amount": "40",
        "expense_date": today, "vehicle_id": vehicle["id"],
        "driver_id": driver["id"], "responsible_party": "driver", "payment_status": "paid",
    })
    assert expense.status_code == 201

    obligations = client.get(f"/api/v1/payments?driver_id={driver['id']}").json()
    due_today = next(item for item in obligations if item["due_date"] == today)
    payment = client.post("/api/v1/payments", json={
        "obligation_id": due_today["id"], "amount_received": "25",
        "payment_date": today,
    })
    assert payment.status_code == 201

    before = client.get(
        f"/api/v1/analytics/dashboard?start_date={today}&end_date={today}"
    ).json()
    assert float(before["expected_income"]) == 100
    assert float(before["collected_income"]) == 25
    assert float(before["outstanding_payments"]) == 75
    assert float(before["total_expenses"]) == 40

    assert client.delete(f"/api/v1/drivers/{driver['id']}").status_code == 204
    after_driver_delete = client.get(
        f"/api/v1/analytics/dashboard?start_date={today}&end_date={today}"
    ).json()
    assert float(after_driver_delete["expected_income"]) == 0
    assert float(after_driver_delete["outstanding_payments"]) == 0
    assert float(after_driver_delete["collected_income"]) == 25
    assert float(after_driver_delete["total_expenses"]) == 40

    detached = next(item for item in client.get("/api/v1/payments").json()
                    if item["id"] == due_today["id"])
    assert detached["is_excluded_from_projection"] is True

    performance = client.get(
        f"/api/v1/analytics/vehicles?start_date={today}&end_date={today}"
    ).json()
    row = next(item for item in performance if item["vehicle_id"] == vehicle["id"])
    assert float(row["expected_income"]) == 0
    assert float(row["outstanding_payments"]) == 0
    assert float(row["collected_income"]) == 25

def test_vehicle_delete_excludes_projections_and_retains_expenses(client):
    today = date.today().isoformat()
    vehicle = client.post("/api/v1/vehicles", json={
        "registration": "VEHICLE-DELETE-1", "make": "Honda", "model": "Fit", "year": 2021,
    }).json()
    driver = client.post("/api/v1/drivers", json={
        "name": "Current Driver", "vehicle_id": vehicle["id"],
        "payment_amount": "100", "payment_frequency": "weekly",
        "first_due_date": today,
    }).json()
    expense = client.post("/api/v1/expenses", json={
        "description": "Historical repairs", "category": "repairs", "amount": "55",
        "expense_date": today, "vehicle_id": vehicle["id"],
        "responsible_party": "owner", "payment_status": "paid",
    })
    assert expense.status_code == 201

    obligation = next(
        item for item in client.get(f"/api/v1/payments?driver_id={driver['id']}").json()
        if item["due_date"] == today
    )
    payment = client.post("/api/v1/payments", json={
        "obligation_id": obligation["id"], "amount_received": "30",
        "payment_date": today,
    })
    assert payment.status_code == 201

    assert client.delete(f"/api/v1/vehicles/{vehicle['id']}").status_code == 204
    after_delete = client.get(
        f"/api/v1/analytics/dashboard?start_date={today}&end_date={today}"
    ).json()
    assert float(after_delete["expected_income"]) == 0
    assert float(after_delete["outstanding_payments"]) == 0
    assert float(after_delete["collected_income"]) == 30
    assert float(after_delete["total_expenses"]) == 55

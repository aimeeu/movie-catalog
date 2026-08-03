def test_list_categories_empty(client):
    resp = client.get("/api/categories")
    assert resp.status_code == 200
    assert resp.get_json() == []


def test_list_categories(client, seeded):
    resp = client.get("/api/categories")
    assert resp.status_code == 200
    body = resp.get_json()
    assert len(body) == 1
    assert body[0]["name"] == "Kids"

def test_seed_db_command(app):
    runner = app.test_cli_runner()
    result = runner.invoke(args=["seed-db"])
    assert result.exit_code == 0

    client = app.test_client()
    resp = client.get("/api/categories")
    assert len(resp.get_json()) == 7

    resp = client.get("/api/movies")
    assert len(resp.get_json()) == 8


def test_seed_db_command_is_idempotent(app):
    runner = app.test_cli_runner()
    first = runner.invoke(args=["seed-db"])
    assert first.exit_code == 0

    second = runner.invoke(args=["seed-db"])
    assert second.exit_code == 0
    assert "already seeded" in second.output

    client = app.test_client()
    resp = client.get("/api/categories")
    assert len(resp.get_json()) == 7

    resp = client.get("/api/movies")
    assert len(resp.get_json()) == 8

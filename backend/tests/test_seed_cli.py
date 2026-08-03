def test_seed_db_command(app):
    runner = app.test_cli_runner()
    result = runner.invoke(args=["seed-db"])
    assert result.exit_code == 0

    client = app.test_client()
    resp = client.get("/api/categories")
    assert len(resp.get_json()) == 7

    resp = client.get("/api/movies")
    assert len(resp.get_json()) == 8

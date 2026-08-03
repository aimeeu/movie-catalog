import pytest

from movie_catalog_frontend.api_client import BackendClient, BackendError

from .conftest import BACKEND_URL, CATEGORY, MOVIE


@pytest.fixture
def api_client():
    return BackendClient(BACKEND_URL)


def test_login(api_client, mock_backend):
    mock_backend.post(
        f"{BACKEND_URL}/api/auth/login",
        json={"token": "t", "expires_in": 3600, "user": {"id": 1, "username": "admin"}},
    )
    result = api_client.login("admin", "admin123")
    assert result["token"] == "t"


def test_login_error_raises_backend_error(api_client, mock_backend):
    mock_backend.post(
        f"{BACKEND_URL}/api/auth/login",
        status_code=401,
        json={"error": "Invalid credentials"},
    )
    with pytest.raises(BackendError) as exc_info:
        api_client.login("admin", "wrong")
    assert exc_info.value.status_code == 401
    assert exc_info.value.message == "Invalid credentials"


def test_list_categories(api_client, mock_backend):
    mock_backend.get(f"{BACKEND_URL}/api/categories", json=[CATEGORY])
    assert api_client.list_categories() == [CATEGORY]


def test_list_movies_with_filters(api_client, mock_backend):
    mock_backend.get(f"{BACKEND_URL}/api/movies", json=[MOVIE])
    result = api_client.list_movies(category_id=1, limit=10)
    assert result == [MOVIE]
    assert mock_backend.last_request.qs == {"category_id": ["1"], "limit": ["10"]}


def test_delete_movie_no_content(api_client, mock_backend):
    mock_backend.delete(f"{BACKEND_URL}/api/movies/1", status_code=204)
    api_client.delete_movie("token", 1)


def test_healthz(api_client, mock_backend):
    mock_backend.get(f"{BACKEND_URL}/healthz", json={"status": "ok"})
    assert api_client.healthz() == {"status": "ok"}

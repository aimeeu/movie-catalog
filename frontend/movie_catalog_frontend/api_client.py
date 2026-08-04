import requests


class BackendError(Exception):
    def __init__(self, status_code, message):
        super().__init__(message)
        self.status_code = status_code
        self.message = message


class BackendClient:
    def __init__(self, base_url, timeout=5):
        self.base_url = base_url.rstrip("/")
        self.timeout = timeout
        self.session = requests.Session()

    def _url(self, path):
        return f"{self.base_url}{path}"

    def _raise_for_error(self, resp):
        if resp.status_code >= 400:
            try:
                message = resp.json().get("error", resp.text)
            except ValueError:
                message = resp.text
            raise BackendError(resp.status_code, message)

    def login(self, username, password):
        resp = self.session.post(
            self._url("/api/auth/login"),
            json={"username": username, "password": password},
            timeout=self.timeout,
        )
        self._raise_for_error(resp)
        return resp.json()

    def list_categories(self):
        resp = self.session.get(self._url("/api/categories"), timeout=self.timeout)
        self._raise_for_error(resp)
        return resp.json()

    def list_movies(self, category_id=None, limit=None):
        params = {}
        if category_id is not None:
            params["category_id"] = category_id
        if limit is not None:
            params["limit"] = limit
        resp = self.session.get(
            self._url("/api/movies"), params=params, timeout=self.timeout
        )
        self._raise_for_error(resp)
        return resp.json()

    def get_movie(self, movie_id):
        resp = self.session.get(
            self._url(f"/api/movies/{movie_id}"), timeout=self.timeout
        )
        self._raise_for_error(resp)
        return resp.json()

    def create_movie(self, token, payload):
        resp = self.session.post(
            self._url("/api/movies"),
            json=payload,
            headers={"Authorization": f"Bearer {token}"},
            timeout=self.timeout,
        )
        self._raise_for_error(resp)
        return resp.json()

    def update_movie(self, token, movie_id, payload):
        resp = self.session.put(
            self._url(f"/api/movies/{movie_id}"),
            json=payload,
            headers={"Authorization": f"Bearer {token}"},
            timeout=self.timeout,
        )
        self._raise_for_error(resp)
        return resp.json()

    def delete_movie(self, token, movie_id):
        resp = self.session.delete(
            self._url(f"/api/movies/{movie_id}"),
            headers={"Authorization": f"Bearer {token}"},
            timeout=self.timeout,
        )
        self._raise_for_error(resp)

    def healthz(self):
        resp = self.session.get(self._url("/healthz"), timeout=self.timeout)
        self._raise_for_error(resp)
        return resp.json()

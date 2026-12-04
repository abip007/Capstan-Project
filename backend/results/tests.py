"""
API tests for the results app.

They run against real PostgreSQL and Redis (docker compose locally, service
containers in CI), so they also prove both connections work.
"""
from django.contrib.auth import get_user_model
from django.core.cache import cache
from django.core.files.uploadedfile import SimpleUploadedFile
from django.test import TestCase
from rest_framework.authtoken.models import Token
from rest_framework.test import APIClient

from .models import Result
from .views import cache_key

SAMPLE_CSV = (
    "student_id,student_name,subject,marks,grade\n"
    "STU001,Alice Rahman,Mathematics,92,A+\n"
    "STU001,Alice Rahman,Physics,85,A\n"
    "STU002,Bilal Hossain,Mathematics,67,B\n"
)


def csv_file(content, name="results.csv"):
    return SimpleUploadedFile(name, content.encode("utf-8"), content_type="text/csv")


class BaseAPITest(TestCase):
    def setUp(self):
        cache.clear()
        self.client = APIClient()
        self.user = get_user_model().objects.create_user("teacher", password="pw-for-tests")
        self.token = Token.objects.create(user=self.user)

    def authenticate(self):
        self.client.credentials(HTTP_AUTHORIZATION=f"Token {self.token.key}")

    def upload(self, content, name="results.csv"):
        return self.client.post(
            "/api/results/upload/", {"file": csv_file(content, name)}, format="multipart"
        )


class HealthTests(BaseAPITest):
    def test_health_reports_database_and_redis_ok(self):
        res = self.client.get("/api/health/")
        self.assertEqual(res.status_code, 200)
        self.assertEqual(res.json(), {"status": "ok", "database": "ok", "redis": "ok"})


class LoginTests(BaseAPITest):
    def test_login_returns_token(self):
        res = self.client.post(
            "/api/auth/login/",
            {"username": "teacher", "password": "pw-for-tests"},
            format="json",
        )
        self.assertEqual(res.status_code, 200)
        self.assertEqual(res.json()["token"], self.token.key)

    def test_login_rejects_wrong_password(self):
        res = self.client.post(
            "/api/auth/login/", {"username": "teacher", "password": "nope"}, format="json"
        )
        self.assertEqual(res.status_code, 400)


class UploadTests(BaseAPITest):
    def test_upload_requires_authentication(self):
        res = self.upload(SAMPLE_CSV)
        self.assertEqual(res.status_code, 401)
        self.assertEqual(Result.objects.count(), 0)

    def test_upload_creates_rows(self):
        self.authenticate()
        res = self.upload(SAMPLE_CSV)
        self.assertEqual(res.status_code, 201)
        self.assertEqual(
            res.json(),
            {"created": 3, "updated": 0, "students_affected": 2, "errors": []},
        )
        self.assertEqual(Result.objects.count(), 3)

    def test_reupload_updates_existing_rows(self):
        self.authenticate()
        self.upload(SAMPLE_CSV)
        res = self.upload(SAMPLE_CSV.replace("92,A+", "99,A+"))
        self.assertEqual(res.json()["created"], 0)
        self.assertEqual(res.json()["updated"], 3)
        self.assertEqual(
            Result.objects.get(student_id="STU001", subject="Mathematics").marks, 99
        )

    def test_upload_rejects_missing_file(self):
        self.authenticate()
        res = self.client.post("/api/results/upload/", {}, format="multipart")
        self.assertEqual(res.status_code, 400)

    def test_upload_rejects_non_csv(self):
        self.authenticate()
        res = self.upload(SAMPLE_CSV, name="results.txt")
        self.assertEqual(res.status_code, 400)

    def test_upload_rejects_non_utf8(self):
        self.authenticate()
        bad = SimpleUploadedFile("r.csv", b"\xff\xfe\xfa", content_type="text/csv")
        res = self.client.post("/api/results/upload/", {"file": bad}, format="multipart")
        self.assertEqual(res.status_code, 400)

    def test_upload_rejects_missing_columns(self):
        self.authenticate()
        res = self.upload("student_id,subject\nSTU001,Maths\n")
        self.assertEqual(res.status_code, 400)
        self.assertIn("grade", res.json()["detail"])

    def test_upload_reports_bad_rows(self):
        self.authenticate()
        content = (
            "student_id,student_name,subject,marks,grade\n"
            "STU001,Alice,Mathematics,92,A+\n"
            ",Nobody,Physics,50,C\n"
            "STU001,Alice,Physics,abc,A\n"
            "STU001,Alice,English,1000,A\n"
            ",,,,\n"
        )
        res = self.upload(content)
        self.assertEqual(res.status_code, 201)
        body = res.json()
        self.assertEqual(body["created"], 1)
        self.assertEqual([e["line"] for e in body["errors"]], [3, 4, 5])

    def test_upload_with_only_bad_rows_is_rejected(self):
        self.authenticate()
        res = self.upload("student_id,student_name,subject,marks,grade\nX,Y,Z,abc,A\n")
        self.assertEqual(res.status_code, 400)


class LookupTests(BaseAPITest):
    def setUp(self):
        super().setUp()
        self.authenticate()
        self.upload(SAMPLE_CSV)
        self.client.credentials()  # lookups are public

    def test_unknown_student_returns_404(self):
        res = self.client.get("/api/results/NOPE/")
        self.assertEqual(res.status_code, 404)

    def test_second_lookup_is_served_from_cache(self):
        first = self.client.get("/api/results/STU001/")
        self.assertEqual(first.status_code, 200)
        self.assertEqual(first.json()["source"], "database")
        self.assertEqual(first.json()["total_marks"], "177.00")
        self.assertEqual(first.json()["average"], "88.50")
        self.assertIsNotNone(cache.get(cache_key("STU001")))

        second = self.client.get("/api/results/STU001/")
        self.assertEqual(second.json()["source"], "cache")
        self.assertEqual(second.json()["subjects"], first.json()["subjects"])

    def test_upload_invalidates_cached_result(self):
        self.client.get("/api/results/STU001/")
        self.authenticate()
        self.upload(SAMPLE_CSV.replace("92,A+", "50,C"))
        self.client.credentials()

        res = self.client.get("/api/results/STU001/")
        self.assertEqual(res.json()["source"], "database")
        self.assertEqual(res.json()["subjects"][0]["marks"], "50.00")


class ModelTests(TestCase):
    def test_str(self):
        r = Result(student_id="STU9", student_name="N", subject="Art", marks=10, grade="F")
        self.assertEqual(str(r), "STU9 - Art: 10")

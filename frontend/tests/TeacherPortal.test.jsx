import { describe, expect, it } from "vitest";
import { render, screen } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import TeacherPortal from "../src/components/TeacherPortal.jsx";
import { mockFetch } from "./helpers.js";

const csv = () => new File(["student_id\n"], "results.csv", { type: "text/csv" });

describe("TeacherPortal", () => {
  it("logs in and stores the token", async () => {
    mockFetch({ body: { token: "tok123" } });
    const user = userEvent.setup();
    render(<TeacherPortal />);

    await user.type(screen.getByPlaceholderText("Username"), "teacher");
    await user.type(screen.getByPlaceholderText("Password"), "pw");
    await user.click(screen.getByRole("button", { name: "Login" }));

    expect(await screen.findByText("Upload Results (CSV)")).toBeInTheDocument();
    expect(localStorage.getItem("teacherToken")).toBe("tok123");
  });

  it("shows a login error", async () => {
    mockFetch({ status: 400, body: { non_field_errors: ["Unable to log in"] } });
    render(<TeacherPortal />);
    await userEvent.click(screen.getByRole("button", { name: "Login" }));
    expect(await screen.findByText("Unable to log in")).toBeInTheDocument();
  });

  it("uploads a CSV and shows the summary with skipped rows", async () => {
    localStorage.setItem("teacherToken", "tok123");
    mockFetch({
      status: 201,
      body: {
        created: 2,
        updated: 1,
        students_affected: 2,
        errors: [{ line: 4, error: "marks must be a number" }],
      },
    });
    const user = userEvent.setup();
    const { container } = render(<TeacherPortal />);

    const upload = screen.getByRole("button", { name: "Upload" });
    expect(upload).toBeDisabled();
    await user.upload(container.querySelector('input[type="file"]'), csv());
    await user.click(upload);

    expect(await screen.findByText("1 row(s) skipped:")).toBeInTheDocument();
    expect(screen.getByText("Line 4: marks must be a number")).toBeInTheDocument();
  });

  it("returns to login when the token is rejected", async () => {
    localStorage.setItem("teacherToken", "stale");
    mockFetch({ status: 401, body: { detail: "Invalid token." } });
    const user = userEvent.setup();
    const { container } = render(<TeacherPortal />);

    await user.upload(container.querySelector('input[type="file"]'), csv());
    await user.click(screen.getByRole("button", { name: "Upload" }));

    expect(await screen.findByRole("heading", { name: "Teacher Login" })).toBeInTheDocument();
    expect(localStorage.getItem("teacherToken")).toBeNull();
  });

  it("shows row errors returned with a failed upload", async () => {
    localStorage.setItem("teacherToken", "tok123");
    mockFetch({
      status: 400,
      body: {
        created: 0,
        updated: 0,
        students_affected: 0,
        errors: [{ line: 2, error: "marks must be a number" }],
      },
    });
    const user = userEvent.setup();
    const { container } = render(<TeacherPortal />);
    await user.upload(container.querySelector('input[type="file"]'), csv());
    await user.click(screen.getByRole("button", { name: "Upload" }));
    expect(await screen.findByText("Line 2: marks must be a number")).toBeInTheDocument();
  });

  it("logs out", async () => {
    localStorage.setItem("teacherToken", "tok123");
    render(<TeacherPortal />);
    await userEvent.click(screen.getByRole("button", { name: "Logout" }));
    expect(screen.getByRole("heading", { name: "Teacher Login" })).toBeInTheDocument();
    expect(localStorage.getItem("teacherToken")).toBeNull();
  });
});

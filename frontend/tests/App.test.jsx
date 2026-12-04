import { describe, expect, it } from "vitest";
import { render, screen } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import App from "../src/App.jsx";

describe("App", () => {
  it("shows the student search first and switches tabs", async () => {
    const user = userEvent.setup();
    render(<App />);
    expect(screen.getByRole("heading", { name: "Check Your Result" })).toBeInTheDocument();

    await user.click(screen.getByRole("button", { name: "Teacher Portal" }));
    expect(screen.getByRole("heading", { name: "Teacher Login" })).toBeInTheDocument();

    await user.click(screen.getByRole("button", { name: "Check Result" }));
    expect(screen.getByRole("heading", { name: "Check Your Result" })).toBeInTheDocument();
  });
});

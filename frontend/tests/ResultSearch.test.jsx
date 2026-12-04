import { describe, expect, it } from "vitest";
import { render, screen } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import ResultSearch from "../src/components/ResultSearch.jsx";
import { mockFetch, sampleResult } from "./helpers.js";

describe("ResultSearch", () => {
  it("does nothing for an empty id", async () => {
    const fetch = mockFetch();
    render(<ResultSearch />);
    await userEvent.click(screen.getByRole("button", { name: "Search" }));
    expect(fetch).not.toHaveBeenCalled();
  });

  it("shows the result table and where it was served from", async () => {
    mockFetch({ body: sampleResult }, { body: { ...sampleResult, source: "cache" } });
    const user = userEvent.setup();
    render(<ResultSearch />);

    await user.type(screen.getByPlaceholderText(/Student ID/), "  STU001 ");
    await user.click(screen.getByRole("button", { name: "Search" }));

    expect(await screen.findByText("Alice Rahman")).toBeInTheDocument();
    expect(screen.getByText("served from database")).toBeInTheDocument();
    expect(screen.getByText("Mathematics")).toBeInTheDocument();
    expect(screen.getByText("177.00 / 88.50")).toBeInTheDocument();

    await user.click(screen.getByRole("button", { name: "Search" }));
    expect(await screen.findByText("served from cache")).toBeInTheDocument();
  });

  it("shows the error message when the student is unknown", async () => {
    mockFetch({ status: 404, body: { detail: "No result found for student ID 'X'." } });
    render(<ResultSearch />);
    await userEvent.type(screen.getByPlaceholderText(/Student ID/), "X");
    await userEvent.click(screen.getByRole("button", { name: "Search" }));
    expect(await screen.findByText(/No result found/)).toBeInTheDocument();
  });
});

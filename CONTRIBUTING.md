# Contributing to Loud

Thanks for helping! Loud is deliberately small: it does one job, uses public APIs only, and has no
third-party dependencies. Changes that keep it that way are the easiest to merge.

## Getting started

1. Fork and clone the repo.
2. Build and test (see **Build from source** in the README).
3. Make your change on a branch, with tests for any logic you touch.

## Guidelines

- **Logic goes where it can be tested.** Parsing, formatting and decisions live in plain Swift value
  types with unit tests; the UI layer stays thin.
- **No private APIs, no network calls, no analytics.**
- Keep commits small, with messages that say *why*.
- Run the tests before opening a pull request. CI runs them too.

## Reporting bugs and ideas

Open an issue using the templates. For bugs, include your macOS version and Mac model.

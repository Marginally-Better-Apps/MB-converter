#!/usr/bin/env python3
"""Run clipboard import regressions on macOS without touching the system clipboard."""
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]


def run(*args, **kwargs):
    return subprocess.run(list(map(str, args)), cwd=ROOT, check=True, **kwargs)


def main():
    with tempfile.TemporaryDirectory(prefix="mb-clipboard-tests-") as directory:
        work = Path(directory)
        sources = []
        for source in ["Core/IO/ImportService.swift", "Features/Home/HomeViewModel.swift"]:
            destination = work / Path(source).name
            destination.write_text((ROOT / source).read_text().replace("import UIKit\n", ""))
            sources.append(destination)
        executable = work / "clipboard-tests"
        run("xcrun", "swiftc", "-swift-version", "5", "-module-cache-path", work / "cache",
            *sources, "Core/IO/ImportError.swift", "Core/IO/ImportStorage.swift", "Core/IO/SharedImportInbox.swift",
            "Core/Compatibility/FormatMatrix.swift",
            "Tests/Fixtures/ClipboardHostSupport.swift", "Tests/ClipboardImportTests.swift", "-o", executable)
        run(executable, timeout=60)


if __name__ == "__main__":
    main()

"""Build the bundled TTF fonts from Fontsource packages on npm.

Flutter, and so Flet, needs TTF or OTF files. Fontsource publishes each font as WOFF2
files split by character subset, so for every font in `journal.fonts.BUNDLED_FONTS`
this script:

1. downloads the package from the npm registry,
2. decompresses the WOFF2 files for the latin and latin-ext subsets,
3. drops from latin-ext the characters latin already has, then merges the two,
4. writes one TTF per style to src/journal/assets/fonts/, with the license beside it.

Run it once, whenever the list of bundled fonts changes, and commit the output:

    uv run python scripts/build_fonts.py
"""

from __future__ import annotations

import io
import tarfile
import tempfile
from pathlib import Path

import httpx
from fontTools import subset
from fontTools.merge import Merger
from fontTools.ttLib import TTFont

from journal.fonts import BUNDLED_FONTS, BundledFont, bundled_fonts_dir

REGISTRY = "https://registry.npmjs.org"
SUBSETS = ("latin", "latin-ext")
WEIGHT = 400


def download_package(client: httpx.Client, package: str, into: Path) -> tuple[Path, str]:
    """Download and unpack @fontsource/<package>; return its folder and version."""
    metadata = client.get(f"{REGISTRY}/@fontsource%2f{package}/latest").raise_for_status().json()
    tarball = client.get(metadata["dist"]["tarball"]).raise_for_status().content
    destination = into / package
    with tarfile.open(fileobj=io.BytesIO(tarball), mode="r:gz") as archive:
        archive.extractall(destination, filter="data")
    return destination / "package", metadata["version"]


def build_style(package_dir: Path, package: str, style: str, output: Path, work: Path) -> None:
    """Merge the subsets of one style (normal or italic) into a single TTF."""
    parts = []
    for name in SUBSETS:
        woff2 = package_dir / "files" / f"{package}-{name}-{WEIGHT}-{style}.woff2"
        if woff2.exists():
            font = TTFont(woff2)
            font.flavor = None
            parts.append(font)
    if not parts:
        raise FileNotFoundError(f"no {style} files for {package}")

    covered = set(parts[0].getBestCmap())
    paths = []
    for index, font in enumerate(parts):
        if index > 0:
            extra = set(font.getBestCmap()) - covered
            if not extra:
                continue
            font = _keep_only(font, extra)
            covered |= extra
        path = work / f"{package}-{style}-{index}.ttf"
        font.save(path)
        paths.append(path)

    merged = Merger().merge([str(path) for path in paths]) if len(paths) > 1 else TTFont(paths[0])
    merged.save(output)


def _keep_only(font: TTFont, codepoints: set[int]) -> TTFont:
    options = subset.Options()
    options.layout_features = ["*"]
    options.name_IDs = ["*"]
    options.notdef_outline = True
    subsetter = subset.Subsetter(options)
    subsetter.populate(unicodes=codepoints)
    subsetter.subset(font)
    return font


def build_font(client: httpx.Client, font: BundledFont, out_dir: Path, work: Path) -> str:
    package_dir, version = download_package(client, font.package, work)
    build_style(package_dir, font.package, "normal", out_dir / font.regular_file, work)
    if font.italic_file:
        build_style(package_dir, font.package, "italic", out_dir / font.italic_file, work)
    license_dir = out_dir / "licenses"
    license_dir.mkdir(exist_ok=True)
    (license_dir / f"{font.package}.txt").write_bytes((package_dir / "LICENSE").read_bytes())
    return f"@fontsource/{font.package}@{version}"


def main() -> None:
    out_dir = bundled_fonts_dir()
    out_dir.mkdir(parents=True, exist_ok=True)
    sources = []
    with tempfile.TemporaryDirectory() as tmp, httpx.Client(timeout=60) as client:
        for font in BUNDLED_FONTS:
            sources.append(build_font(client, font, out_dir, Path(tmp)))
            print("built", font.family)
    header = (
        "Built by scripts/build_fonts.py from these Fontsource packages "
        f"(weight {WEIGHT}, subsets {', '.join(SUBSETS)}).\n"
        "Every font is under the SIL Open Font License 1.1; see licenses/.\n\n"
    )
    (out_dir / "SOURCES.txt").write_text(header + "\n".join(sources) + "\n")


if __name__ == "__main__":
    main()

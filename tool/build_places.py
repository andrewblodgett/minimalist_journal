"""Write assets/places.tsv.gz, the towns lib/core/place_names.dart names places by.

Run it once, and again only to refresh the list; commit what it writes:

    uv run --with geonamescache==3.0.2 tool/build_places.py

The towns are GeoNames' (geonames.org, CC BY 4.0) of 1000 people or more, as packed
by geonamescache. Each line is a name, its state or country, latitude and longitude.
"""

import gzip
from pathlib import Path

import geonamescache

OUTPUT = Path("assets/places.tsv.gz")
SMALLEST_TOWN = 1000


def main():
    source = geonamescache.GeonamesCache(min_city_population=SMALLEST_TOWN)
    countries = {code: country["name"] for code, country in source.get_countries().items()}
    lines = sorted(line(town, countries) for town in source.get_cities().values())
    # No time stamp, so the same towns always make the same file.
    OUTPUT.write_bytes(gzip.compress("\n".join(lines).encode(), 9, mtime=0))
    print(f"{len(lines)} towns, {OUTPUT.stat().st_size // 1024} KiB")


def line(town, countries):
    country = town["countrycode"]
    # Americans say which state; everyone else is told apart well enough by country.
    region = town["admin1code"] if country == "US" else countries.get(country, country)
    # Three decimals is about a hundred metres, plenty for the middle of a town.
    return f"{town['name']}\t{region}\t{town['latitude']:.3f}\t{town['longitude']:.3f}"


if __name__ == "__main__":
    main()

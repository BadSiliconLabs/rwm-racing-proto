#!/bin/sh
# usage: fetch_osm.sh S W N E out.json
B="$1,$2,$3,$4"
curl -sS -A "orsetto-bake" -o "$5" --data-urlencode "data=[out:json][timeout:300];(
way[\"highway\"~\"^(motorway|trunk|primary|secondary|tertiary|unclassified|residential|track|service)$\"]($B);
way[\"natural\"~\"^(water|shingle|scrub|grassland|heath|wood|bare_rock|sand)$\"]($B);
relation[\"natural\"~\"^(water|shingle|scrub|grassland|heath|wood)$\"]($B);
way[\"waterway\"~\"^(riverbank|river|canal|stream)$\"]($B);
way[\"landuse\"~\"^(forest|farmland|meadow|orchard|residential|industrial|quarry)$\"]($B);
relation[\"landuse\"~\"^(forest|residential)$\"]($B);
);out geom;" https://overpass-api.de/api/interpreter

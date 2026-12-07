"""GenX's New York zones and the NYISO load zones each one covers.

GenX models New York as eight zones (numbers 2 to 9 in its Network.csv). Two of them combine NYISO load zones: C&E
covers C and E, and G-I covers G, H and I. A pool is named by its GenX zone and covers that zone's NYISO load zones;
capacity that GenX places in a zone is matched or sited within its pool.
"""
GENX_ZONES = {2: "A", 3: "B", 4: "C&E", 5: "D", 6: "F", 7: "G-I", 8: "J", 9: "K"}   # GenX zone number -> name
POOLS = {"A": ["A"], "B": ["B"], "C&E": ["C", "E"], "D": ["D"], "F": ["F"], "G-I": ["G", "H", "I"], "J": ["J"],
         "K": ["K"]}
NYISO_ZONES = list("ABCDEFGHIJK")
COMBINED = {k: v for k, v in POOLS.items() if len(v) > 1}


def pool_of(zone):
    """The pool (GenX zone name) that covers a NYISO load zone."""
    for pool, zones in POOLS.items():
        if zone in zones:
            return pool
    raise KeyError(f"{zone!r} is not a NYISO load zone")

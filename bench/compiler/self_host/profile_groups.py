"""Summarize disjoint, recognizable leaf-symbol families for the pinned compiler."""
from collections import Counter

# The runtime's short top-level names also occur in compiler source. Match the
# full names in the verified symbolized build for these functions.
RUNTIME = {
    "heap allocation and collection": {
        ".allocate", "dart.57._mark", "dart.71._markFields", "dart.53._take",
        "dart.63._sweep", "dart.80._nextWord", "dart.48._found", "dart.64.sweptBytes",
    },
    "runtime type tests and casts": {
        "dart.140._castTo", "dart.32._isInstance", "dart.34._isSubclass",
        "dart.4.isInstance", "dart.31.isSubtype", "dart.595._isRecordOf",
    },
    "dartc translation and optimization": {
        "dart.401.reversePostorder", "dart.403._usedOutside",
        "dart.427._externals", "dart.3591._isHiddenSubclass",
    },
}
CLASSES = {
    "SDK maps and sets": {
        "_LinkedHashMapMixin", "_LinkedHashSetMixin", "_HashBase",
        "_OperatorEqualsAndHashCode", "_CompactIterator", "LinkedHashMap", "LinkedHashSet",
    },
    "SDK lists and iterators": {
        "_GrowableList", "_Array", "_ArrayIterator", "ListBase", "ListIterator",
        "WhereIterator", "WhereTypeIterator",
    },
    "SDK string implementations": {"_OneByteString", "_TwoByteString", "_StringBase", "StringBuffer"},
    "dartc translation and optimization": {
        "ClosureTable", "ProgramTranslator", "FunctionTranslator", "Calls",
        "_ClassFlow", "Dominators", "Selection", "ObjectLayout", "FunctionBuilder",
    },
    "analyzer AST and elements": {
        "LibraryElementImpl", "FormalParameterElementImpl", "MethodElementImpl",
        "NodeListImpl", "InterfaceElementImpl", "ClassElementImpl", "InterfaceTypeImpl",
        "SimpleIdentifierImpl", "TypeSystemImpl",
    },
}


def selected_groups(functions):
    counts = Counter()
    for symbol, hits in functions:
        parts = symbol.split(".", 2)
        name = parts[2] if len(parts) == 3 and parts[0] == "dart" else symbol
        owner = name.removeprefix("adapt ").partition(".")[0]
        group = next((g for g, names in RUNTIME.items() if symbol in names), None)
        if group is None:
            group = next((g for g, names in CLASSES.items() if owner in names), None)
        counts[group or ("outside executable" if symbol.startswith("[outside") else "other symbols")] += hits
    return dict(counts.most_common())

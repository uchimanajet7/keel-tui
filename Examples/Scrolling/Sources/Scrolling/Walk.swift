/// Stops and notes from a fictional town's walking guide.
struct Walk {
    let name: String
    let note: String
    let stops: [String]

    struct Stop {
        let walk: Walk
        let index: Int
        var name: String { walk.stops[index] }
    }

    static let stopsByRow = guide.flatMap { walk in
        walk.stops.indices.map { Stop(walk: walk, index: $0) }
    }

    static let guide = [
        Walk(name: "Harbor walk",
             note: "On the quay sign, Cafe\u{301} ends in e\u{301} (e with an acute accent). Follow the blue rail down to the ferry.",
             stops: ["Ferry landing", "Cafe\u{301} sign (accented e)", "Tide clock", "Lantern pier", "Boathouse steps"]),
        Walk(name: "Market morning",
             note: "Start where the bread comes out of the oven. The flower sellers set up on the far side of the square.",
             stops: ["Corner bakery", "Spice hall", "Covered arcade", "Fruit stalls", "Flower square"]),
        Walk(name: "Along the canal",
             note: "Cross 桜橋 (Cherry Bridge) for the towpath. At the lock, look back for a view of the waterwheel.",
             stops: ["桜橋 (Cherry Bridge)", "Towpath gate", "Lock keeper's cottage", "Waterwheel", "Reed bank"]),
        Walk(name: "Workshop lane",
             note: "Listen for the potter's wheel before the bend. Beyond the courtyard, colored glass catches the afternoon light.",
             stops: ["Pottery courtyard", "Paper studio", "Weaver's loft", "Glass gallery", "Copper workshop"]),
        Walk(name: "The old railway",
             note: "A painted line follows the former track. The platform canopy still shelters the benches at the terminus.",
             stops: ["Station arch", "Signal box", "Parcel office", "Platform garden", "Engine shed"]),
        Walk(name: "Orchard hill",
             note: "The shaded steps climb between pear trees. Take the level path past the press to reach the hilltop bench.",
             stops: ["Pear orchard", "Cider press", "Stone steps", "Windbreak", "Hilltop bench"]),
        Walk(name: "Library quarter",
             note: "Turn the corner at the bookshop window. Sunlight from the reading room falls across the mosaic floor.",
             stops: ["Map room", "Bookshop window", "Print archive", "Mosaic hall", "Reading terrace"]),
        Walk(name: "Wetland path",
             note: "Stay on the boardwalk as the ground gives way to water. The last bend opens onto a quiet bird hide.",
             stops: ["Willow gate", "Marsh boardwalk", "Heron pool", "Sedge island", "Bird hide"]),
        Walk(name: "Theater district",
             note: "Old playbills line the passage beside the stage door. Walk under the footbridge to find the open-air stage.",
             stops: ["Ticket booth", "Costume room", "Playbill passage", "Stage door", "Amphitheater"]),
        Walk(name: "Observatory ridge",
             note: "The sundial marks the start of the climb. The dome comes into view just past the last pine tree.",
             stops: ["Sundial lawn", "Compass rose", "Pine lookout", "Telescope dome", "Star chart wall"]),
        Walk(name: "Mill stream",
             note: "Follow the sound of running water to the sluice. The footpath returns along the dry side of the mill.",
             stops: ["Mill pond", "Sluice gate", "Grain store", "Footbridge", "Miller's yard"]),
        Walk(name: "Evening shore",
             note: "Walk west along the beach while the fishing boats come home. The lighthouse steps offer a clear view of the sunset.",
             stops: ["Shell beach", "Net drying racks", "Salt meadow", "West breakwater", "Lighthouse steps"])
    ]
}

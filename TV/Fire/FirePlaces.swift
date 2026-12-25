// Made by Art/Fire/metal.py: where each pass looks for its pictures.
enum FirePlaces {
    static let of: [String: [String: Int]] = [
        "push": ["airTex": 3, "flameTex": 4],
        "swell": ["airTex": 3, "flameTex": 4],
        "press": ["pressTex": 3, "swellTex": 4],
        "settle": ["airTex": 3, "pressTex": 4],
        "burn": ["airTex": 3, "flameTex": 4, "woodTex": 5],
        "glow": ["flame0Tex": 3, "flame1Tex": 4, "flame2Tex": 5, "lastTex": 6],
        "blur": ["srcTex": 3],
        "light": ["glowTex": 3, "lastTex": 4],
        "scene": ["tintTex": 3, "litATex": 4, "litBTex": 5, "frontTex": 6, "flame0Tex": 7, "flame1Tex": 8, "flame2Tex": 9, "glowTex": 10, "lightTex": 11, "fieldTex": 12, "emberTex": 13],
        "spark": [:],
        "room": ["barkTex": 3, "reliefTex": 4, "endTex": 5, "brickTex": 6, "brickReliefTex": 7, "coalTex": 8, "stampTex": 9],
        "wood": ["barkTex": 3, "reliefTex": 4, "endTex": 5, "brickTex": 6, "brickReliefTex": 7, "coalTex": 8, "stampTex": 9],
        "copy": ["srcTex": 3],
        "keep": ["tintTex": 3, "litATex": 4, "litBTex": 5, "frontTex": 6],
        "ember": ["litBTex": 3],
        "field": ["srcTex": 3],
    ]
}

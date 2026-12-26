// Pops in the wood: steam or sap bursting out. One pop throws the sparks, puffs the flame, flashes on the
// bricks and makes the crackle, all from the same few numbers.
layout(std140) uniform Pops {
    vec4 popAt[12];     // where on the picture's plane (x, z), seconds since, how strong; newest first, then zeros
    vec4 popHow[12];    // its own number, which sheet of flame, which way it blew (x, z)
    vec4 poker[2];      // the fire iron: its tip (x, y, z) and whether it is there; the hand that holds it
    vec4 imp[2];        // who lives in the embers, a small flame: where (x, z), how far out he is, how he feels; where he looks (x, z), how open his eyes are, his fidgeting
};

float popAge(int i) { return popAt[i].z; }

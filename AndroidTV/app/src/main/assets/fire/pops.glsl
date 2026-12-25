// Pops in the wood: steam or sap bursting out. One pop throws the sparks, puffs the flame, flashes on the
// bricks and makes the crackle, all from the same few numbers.
layout(std140) uniform Pops {
    vec4 popAt[12];     // where on the picture's plane (x, z), seconds since, how strong; newest first, then zeros
    vec4 popHow[12];    // its own number, which sheet of flame, which way it blew (x, z)
};

float popAge(int i) { return popAt[i].z; }

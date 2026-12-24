import Toybox.Lang;

// test: the parameters of an autoplay ride (written by the test runner before each build)
(:autoplay)
const AP_STEPS = 8; // route-up steps asked of the server
(:autoplay)
const AP_PF = 30; // tiles of the route ahead kept in Storage (Prefetch pfTiles; 0: off)
(:autoplay)
const AP_BT_MS = 1400; // each tile request delayed this long, as over Bluetooth (two at once: 2300 ms measured with
// the cut format's 2.3 KB, 1400 estimated for the cells format's 1 KB)
(:autoplay)
const AP_STORE_MS = 300; // to read a tile from Storage and draw it (350 with the cut format)

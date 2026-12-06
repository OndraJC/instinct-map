import Toybox.Lang;

// test: the parameters of an autoplay ride (written by the test runner before each build)
(:autoplay)
const AP_STEPS = 8; // route-up steps asked of the server
(:autoplay)
const AP_PF = 30; // tiles of the route ahead kept in Storage (Prefetch pfTiles; 0: off)
(:autoplay)
const AP_BT_MS = 3000; // each tile request delayed this long, as over Bluetooth

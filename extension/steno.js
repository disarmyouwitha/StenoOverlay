const stenoRows = [
  [
    ["#", "1–0", ...Array.from("1234567890", n => "Digit" + n), "Minus", "Equal"],
  ],
  [
    ["S-", "Q", "KeyQ"], ["T-", "W", "KeyW"], ["P-", "E", "KeyE"], ["H-", "R", "KeyR"],
    ["*", "T Y", "KeyT", "KeyY"],
    ["-F", "U", "KeyU"], ["-P", "I", "KeyI"], ["-L", "O", "KeyO"], ["-T", "P", "KeyP"],
    ["-D", "[", "BracketLeft"],
  ],
  [
    ["S-", "A", "KeyA"], ["K-", "S", "KeyS"], ["W-", "D", "KeyD"], ["R-", "F", "KeyF"],
    ["*", "G H", "KeyG", "KeyH"],
    ["-R", "J", "KeyJ"], ["-B", "K", "KeyK"], ["-G", "L", "KeyL"], ["-S", ";", "Semicolon"],
    ["-Z", "'", "Quote"],
  ],
  [
    ["A-", "C", "KeyC"], ["O-", "V", "KeyV"], ["-E", "N", "KeyN"], ["-U", "M", "KeyM"],
  ],
];

const stenoKeysByCode = new Map(
  stenoRows.flat().flatMap(([key, , ...codes]) => codes.map(code => [code, key])),
);

const stenoBanks = [
  ["#", "S-", "T-", "K-", "P-", "W-", "H-", "R-"],
  ["A-", "O-", "*", "-E", "-U"],
  ["-F", "-R", "-P", "-B", "-L", "-G", "-T", "-S", "-D", "-Z"],
];

const stenoDigits = new Map([
  ["S-", "1"], ["T-", "2"], ["P-", "3"], ["H-", "4"], ["A-", "5"], ["O-", "0"],
  ["-F", "6"], ["-P", "7"], ["-L", "8"], ["-T", "9"],
]);

function formatStenoStroke(keys) {
  const useDigits = keys.has("#") && [...keys].some(key => stenoDigits.has(key));
  const [left, center, right] = stenoBanks.map(bank => bank
    .filter(key => keys.has(key) && !(useDigits && key === "#"))
    .map(key => (useDigits && stenoDigits.get(key)) || key.replace("-", ""))
    .join(""));
  return left + (center || (right ? "-" : "")) + right;
}

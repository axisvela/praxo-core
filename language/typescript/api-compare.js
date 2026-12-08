const normalize = (value) => value.replace(/\r\n/g, "\n");

const matches = (actual, expected) => normalize(actual) === normalize(expected);

module.exports = { matches, normalize };

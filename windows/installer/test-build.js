// A build to try before a release (npm run dist:test): the same installer, but without the update
// feed, or it would replace itself with the last release at the first launch.
const { build } = require('../package.json');

module.exports = { ...build, publish: null, extraMetadata: { version: `${require('../package.json').version}-test` } };

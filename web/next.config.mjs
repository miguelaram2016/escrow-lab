// NEXT_DIST_DIR lets the e2e server build into its own folder so it never clobbers a running demo.
export default {distDir: process.env.NEXT_DIST_DIR || '.next'};

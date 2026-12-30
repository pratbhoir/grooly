// Older template syntax that Svelte 5 still supports; everything else is reported.
const known = new Set(['action_deprecated', 'class_directive_deprecated', 'const_tag_deprecated'])
export default { compilerOptions: { warningFilter: (w) => !known.has(w.code) } }

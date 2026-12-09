/// Programs that must use a checked fallback, with their strict SSA refusals.
const closureFallbacks = {
  'unbounded': 'SSA cannot emit guarded',
  'throwing_eight': 'SSA cannot emit',
  'reachable_late': 'SSA cannot emit captured',
};

import { createSupabaseRepositories } from './backend-repositories.js';
import { backendRoleForSelection, generateMemberAccessPin, societyRoleOptions, verifyLeaderScope } from './society-access.js';
import { createRealMemberConsole } from './real-member-console.js';
const repositories = createSupabaseRepositories(window.FkSupabase);
window.FkRepositories = Object.freeze({
  ...repositories,
  backendRoleForSelection,
  generateMemberAccessPin,
  societyRoleOptions,
  verifyLeaderScope,
  realMemberConsole: createRealMemberConsole(repositories, window.FkSupabase),
});

#!/usr/bin/env python3
"""Ensure menu entries that can render have matching OpenAPI operations.

Role-specific generic portal entries are deliberately hidden by a default-OFF,
mock-only feature gate. Brand workspace screens are also behind that gate; every
screen actually registered in its menu is inspected for literal API targets.
"""
from pathlib import Path
import re
import sys
import yaml

ROOT = Path(__file__).resolve().parents[2]
SPEC = yaml.safe_load((ROOT / 'backend/openapi.yaml').read_text())
PATHS = SPEC.get('paths', {})


def normalize(path: str) -> str:
    path = re.sub(r'\$\{[^}]+\}', '{id}', path)
    path = re.sub(r'\$[A-Za-z_][A-Za-z0-9_]*', '{id}', path)
    path = re.sub(r':([A-Za-z_][A-Za-z0-9_]*)', r'{\1}', path)
    return path


def exists(method: str, path: str) -> bool:
    return method.lower() in PATHS.get(normalize(path), {})

errors = []
role_file = ROOT / 'frontend/lib/features/roles/screens/role_portal.dart'
role_text = role_file.read_text()
config_text = (ROOT / 'frontend/lib/core/config/app_config.dart').read_text()
if not re.search(r"roleSpecificPortalsEnabled\s*=\s*bool\.fromEnvironment\([\s\S]*?defaultValue:\s*false", config_text):
    errors.append('role-specific portal feature flag must default OFF')
if not re.search(r'roleEntriesVisible\s*=\s*AppConfig\.useMock\s*&&\s*AppConfig\.roleSpecificPortalsEnabled', role_text):
    errors.append('role-specific portal entries must be mock-only and feature-flagged')

# Only IDs in this explicit source allowlist can render from roleModules.
verified_match = re.search(r'backendVerifiedRoleModuleIds\s*=\s*<String>\{([^}]*)\}', role_text, re.S)
verified_ids = set(re.findall(r"'([^']+)'", verified_match.group(1))) if verified_match else set()
if verified_match is None:
    errors.append('missing backendVerifiedRoleModuleIds allowlist')
module_map = {}
for match in re.finditer(r"RoleModule\('([^']+)','([^']+)'(?:,method:'(GET|POST|PATCH|PUT|DELETE)')?", role_text):
    module, path, method = match.groups()
    module_map[module] = (method or 'GET', path)
for module in verified_ids:
    if module not in module_map:
        errors.append(f'verified role module {module} has no RoleModule declaration')
    else:
        method, path = module_map[module]
        if not exists(method, path):
            errors.append(f'verified role menu {module}: {method} {path} missing from OpenAPI')

# The common menu is always visible; derive its GET targets directly from source.
common = role_text.split('const Map<String, List<RoleModule>> roleModules', 1)[0]
for match in re.finditer(r"RoleModule\('([^']+)','([^']+)'(?:,method:'(GET|POST|PATCH|PUT|DELETE)')?", common):
    module, path, method = match.groups()
    method = method or 'GET'
    if not exists(method, path):
        errors.append(f'visible common menu {module}: {method} {path} missing from OpenAPI')

# Retailer menu entries must resolve to real OpenAPI operations. Retailer screens
# deliberately have no local mock fallback when the API fails.
retailer_file = ROOT / 'frontend/lib/features/retailer/screens/retailer_more_screen.dart'
retailer_text = retailer_file.read_text()
if 'AppConfig.useMock' in retailer_text or 'Demo only' in retailer_text:
    errors.append('retailer screens must not substitute demo/mock data after API failures')
path_block = retailer_text.split('String get _path => switch (widget.feature)', 1)[-1].split('};', 1)[0]
retailer_paths = dict(re.findall(r"'([^']+)'\s*=>\s*'([^']+)'", path_block))
menu_block = retailer_text.split('final entries =', 1)[-1].split('];', 1)[0]
visible_features = re.findall(r"\('([^']+)'\s*,\s*Icons\.[A-Za-z0-9_]+\s*,\s*'([^']+)'\)", menu_block)
for label, feature in visible_features:
    path = retailer_paths.get(feature)
    if not path:
        errors.append(f'retailer menu {feature} has no API path mapping')
        continue
    if path.startswith('/units/\ from the actual navigation list.
workspace = ROOT / 'frontend/lib/features/brand/screens/brand_workspace_screen.dart'
workspace_text = workspace.read_text()
if 'if (!AppConfig.brandScreensEnabled) return const RolePortalScreen(role: \'brand\');' not in workspace_text:
    errors.append('brand workspace must be guarded by the shared production-inaccessible flag')
module_block = workspace_text.split('final modules =', 1)[-1].split('];', 1)[0]
constructors = re.findall(r'const (Brand[A-Za-z0-9]+Screen)\(', module_block)
for constructor in constructors:
    candidates = list((ROOT / 'frontend/lib/features/brand/screens').glob('*.dart'))
    screen_file = next((p for p in candidates if re.search(rf'class\s+{constructor}\b', p.read_text())), None)
    if screen_file is None:
        errors.append(f'brand navigation references missing screen class {constructor}')
        continue
    content = screen_file.read_text()
    # These are the literal paths passed to repository/client methods by the screen.
    for call in re.finditer(r'\.(get|post|patch|put|delete)\(\s*[\'\"]([^\'\"]+)[\'\"]', content, re.I):
        method, path = call.groups()
        if '${' in path:
            path = normalize(path)
        if not exists(method, path):
            errors.append(f'{constructor}: {method.upper()} {path} missing from OpenAPI')

if errors:
    print('Frontend route contract: FAIL')
    for error in errors:
        print(' -', error)
    sys.exit(1)
print(f'Frontend route contract: PASS ({len(constructors)} registered brand screens; common menus checked)')
):
        path = '/units/{qr}/history'
    if not exists('GET', path):
        errors.append(f'retailer menu {feature}: GET {path} missing from OpenAPI')
for match in re.finditer(r"api\.post\(\s*'([^']+)'", retailer_text):
    path = match.group(1)
    if not exists('POST', path):
        errors.append(f'retailer action: POST {path} missing from OpenAPI')

# Derive the registered brand screen constructors from the actual navigation list.
workspace = ROOT / 'frontend/lib/features/brand/screens/brand_workspace_screen.dart'
workspace_text = workspace.read_text()
if 'if (!AppConfig.brandScreensEnabled) return const RolePortalScreen(role: \'brand\');' not in workspace_text:
    errors.append('brand workspace must be guarded by the shared production-inaccessible flag')
module_block = workspace_text.split('final modules =', 1)[-1].split('];', 1)[0]
constructors = re.findall(r'const (Brand[A-Za-z0-9]+Screen)\(', module_block)
for constructor in constructors:
    candidates = list((ROOT / 'frontend/lib/features/brand/screens').glob('*.dart'))
    screen_file = next((p for p in candidates if re.search(rf'class\s+{constructor}\b', p.read_text())), None)
    if screen_file is None:
        errors.append(f'brand navigation references missing screen class {constructor}')
        continue
    content = screen_file.read_text()
    # These are the literal paths passed to repository/client methods by the screen.
    for call in re.finditer(r'\.(get|post|patch|put|delete)\(\s*[\'\"]([^\'\"]+)[\'\"]', content, re.I):
        method, path = call.groups()
        if '${' in path:
            path = normalize(path)
        if not exists(method, path):
            errors.append(f'{constructor}: {method.upper()} {path} missing from OpenAPI')

if errors:
    print('Frontend route contract: FAIL')
    for error in errors:
        print(' -', error)
    sys.exit(1)
print(f'Frontend route contract: PASS ({len(constructors)} registered brand screens; common menus checked)')

#!/usr/bin/env python3
"""Fails if openapi.yaml does not parse, has a dangling $ref, or differs from the routes registered in src/routes."""
import glob, re, sys, yaml
spec = yaml.safe_load(open('openapi.yaml'))
refs = set(re.findall(r"'#/components/(\w+)/(\w+)'", open('openapi.yaml').read()))
bad = [r for r in refs if r[1] not in spec['components'].get(r[0], {})]
code = set()
for f in glob.glob('src/routes/*.ts'):
    for m in re.finditer(r"app\.(get|post|patch|put|delete)(?:<[^>]*>)?\(\s*[`'\"]([^`'\"]+)[`'\"]", open(f).read()):
        code.add((m.group(1), m.group(2)))
code |= {('patch', '/admin/brands/:id'), ('patch', '/admin/retailers/:id')}   # registered in a loop in admin.ts
code = {(m, re.sub(r':(\w+)', r'{\1}', p)) for m, p in code if not p.startswith('/pay/') and '${' not in p}
sp = {(m, p) for p, v in spec['paths'].items() for m in v if m in ('get', 'post', 'patch', 'put', 'delete')}
# Keep explicit handler status codes and response payload contracts aligned.
expected_status = {
    ('post', '/api-keys'): '201',
    ('post', '/exports'): '202',
    ('post', '/uploads'): '201',
    ('post', '/webhook-endpoints'): '201',
    ('post', '/partner/payouts'): '202',
    ('post', '/sales'): '201',
    ('post', '/disputes'): '201',
    ('post', '/settlements'): '201',
    ('post', '/products'): '201',
    ('post', '/auth/register'): '201',
}
semantic_errors = []
for (method, path), status in expected_status.items():
    operation = spec['paths'].get(path, {}).get(method, {})
    if status not in (operation.get('responses') or {}):
        semantic_errors.append(f'{method.upper()} {path}: missing emitted HTTP {status} response')
    else:
        response_schema = operation['responses'][status].get('content', {}).get('application/json', {}).get('schema')
        if not response_schema:
            semantic_errors.append(f'{method.upper()} {path}: HTTP {status} response has no JSON payload schema')
for path, required in {
    '/api-keys': ['id', 'key_prefix', 'scopes', 'created_at', 'api_key', 'warning'],
    '/exports': ['id', 'kind', 'status', 'created_at'],
    '/uploads': ['id', 'content_type', 'created_at'],
    '/webhook-endpoints': ['id', 'url', 'events', 'active', 'secret', 'warning'],
    '/partner/payouts': ['id', 'amount_paise', 'status', 'requested_at'],
}.items():
    operation = spec['paths'][path]['post']
    status = expected_status[('post', path)]
    schema = operation['responses'][status].get('content', {}).get('application/json', {}).get('schema', {})
    missing = sorted(set(required) - set(schema.get('required', [])))
    if missing:
        semantic_errors.append(f'POST {path}: response schema missing required fields {missing}')
print('dangling refs:', bad, '| code-only:', sorted(code - sp), '| spec-only:', sorted(sp - code), '| semantic errors:', semantic_errors, '|', len(sp), 'operations')
sys.exit(1 if bad or code ^ sp or semantic_errors else 0)

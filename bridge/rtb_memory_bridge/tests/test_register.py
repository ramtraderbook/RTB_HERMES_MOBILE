import json
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

import __init__ as plugin


class Context:
    def __init__(self):
        self.tools = {}

    def register_tool(self, name, toolset, schema, handler):
        self.tools[name] = (toolset, schema, handler)


class RegisterTest(unittest.TestCase):
    def test_unavailable(self):
        ctx = Context()
        plugin.register(ctx, env={})
        self.assertEqual(len(ctx.tools), 4)
        for toolset, schema, handler in ctx.tools.values():
            self.assertEqual(toolset, 'rtb_memory')
            self.assertEqual(json.loads(handler({}))['reason'], 'config')

    def test_function_definitions_include_parameters(self):
        ctx = Context()
        plugin.register(ctx, env={})
        for name, fields in plugin._FIELDS.items():
            schema = ctx.tools[name][1]
            self.assertEqual(schema['parameters']['type'], 'object')
            self.assertEqual(set(schema['parameters']['properties']), set(fields))

    def test_identity_and_provenance(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / 'config.json'
            path.write_text('{}')
            config = type('Config', (), {'profiles': {'trusted': {'home_key': 'key'}}, 'url': 'url', 'token': 'token'})()
            ctx = Context()
            with patch.object(plugin, 'BridgeService') as service, patch.object(plugin, 'Outbox'), patch.object(plugin, 'EngramClient'):
                service.return_value.publish.return_value = {'status': 'queued'}
                plugin.register(ctx, env={'RTB_MEMORY_BRIDGE_CONFIG': str(path)}, config_loader=lambda raw, env: config, home_key_resolver=lambda: 'key')
                result = json.loads(ctx.tools['memory_publish'][2]({'profile': 'evil'}, session_id='session'))
                self.assertEqual(result['status'], 'queued')
                service.return_value.publish.assert_called_once_with('trusted', {'profile': 'evil'}, {'session_id': 'session'})
                service.return_value.deliver_pending.assert_called_once()
                other = Context()
                plugin.register(other, env={'RTB_MEMORY_BRIDGE_CONFIG': str(path)}, config_loader=lambda raw, env: config, home_key_resolver=lambda: 'unknown')
                for _, _, handler in other.tools.values():
                    self.assertEqual(json.loads(handler({}))['reason'], 'identity')

"""HTTP client for an isolated local Engram instance."""
import ipaddress
import json
import urllib.error
import urllib.parse
import urllib.request
import uuid


class StoreIdentityError(RuntimeError):
    """The connected store is not the expected store."""


class _NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        return None


class EngramClient:
    def __init__(self, url, token, timeout):
        parsed = urllib.parse.urlsplit(url)
        try:
            address = ipaddress.ip_address(parsed.hostname or '')
            port = parsed.port or (443 if parsed.scheme == 'https' else 80)
        except ValueError as exc:
            raise ValueError('A loopback IP address is required') from exc
        if (parsed.scheme not in ('http', 'https') or not address.is_loopback or
                port == 7437 or parsed.username is not None or parsed.password is not None or
                parsed.path not in ('', '/') or parsed.query or parsed.fragment):
            raise ValueError('Unsafe Engram URL')
        self.url = url.rstrip('/')
        self.token = token
        self.timeout = timeout
        self.opener = urllib.request.build_opener(urllib.request.ProxyHandler({}), _NoRedirect())

    def _request(self, path, data=None):
        body = None if data is None else json.dumps(data).encode('utf-8')
        request = urllib.request.Request(self.url + path, data=body, headers={
            'Authorization': 'Bearer ' + self.token, 'Content-Type': 'application/json'})
        with self.opener.open(request, timeout=self.timeout) as response:
            return json.load(response)

    def health(self):
        return self._request('/health')

    def discover_store_identity(self):
        """Discover the live identity for explicit provisioning only."""
        identity = self.health().get('instance_id')
        if not isinstance(identity, str) or not identity.strip():
            raise StoreIdentityError('Store identity missing or mismatched')
        return identity

    def ensure_store_identity(self, expected_id):
        if not isinstance(expected_id, str) or not expected_id.strip():
            raise StoreIdentityError('Store identity missing or mismatched')
        identity = self.discover_store_identity()
        if identity != expected_id:
            raise StoreIdentityError('Store identity missing or mismatched')
        return identity

    @staticmethod
    def _matches_error(exc, status, field, expected):
        with exc:
            if exc.code != status:
                return False
            try:
                body = json.load(exc)
            except ValueError:
                return False
            return isinstance(body, dict) and body.get(field) == expected

    def save(self, title, content, *, project, type, topic_key, operation_id=None, previous_operation_id=None):
        args = (title, content, project, type, topic_key)
        if previous_operation_id:
            query = urllib.parse.urlencode({'operation_id': previous_operation_id})
            try:
                self._request('/observations/save-result?' + query)
            except urllib.error.HTTPError as exc:
                if not self._matches_error(exc, 404, 'code', 'observation_save_result_not_found'):
                    raise
            else:
                payload = self._prepare_observation(*args, previous_operation_id)
                try:
                    return self._request('/observations', payload)['id']
                except urllib.error.HTTPError as exc:
                    if not self._matches_error(exc, 409, 'error',
                                               'observation operation id conflicts with a different payload'):
                        raise
        payload = self._prepare_observation(*args, operation_id)
        return self._request('/observations', payload)['id']

    def _prepare_observation(self, title, content, project, type, topic_key, operation_id):
        session = str(uuid.uuid4()) if operation_id is None else str(uuid.uuid5(uuid.NAMESPACE_URL, 'rtb-bridge:' + operation_id))
        self._request('/sessions', {'id': session, 'project': project, 'directory': ''})
        payload = {'session_id': session, 'title': title, 'content': content,
                   'project': project, 'type': type, 'topic_key': topic_key}
        if operation_id is not None:
            payload['operation_id'] = operation_id
        return payload

    def search(self, query, *, project, limit):
        params = urllib.parse.urlencode({'q': query, 'project': project, 'limit': limit})
        return self._request('/search?' + params)

    def get(self, id):
        if not isinstance(id, int) or isinstance(id, bool) or id < 1:
            raise ValueError('Observation ID must be a positive integer')
        return self._request('/observations/' + str(id))

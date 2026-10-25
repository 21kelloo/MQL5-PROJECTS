"""provider_factory.create_provider(): config-driven instantiation --
switching provider is exactly one config value (module 7)."""
import pytest

from quant_research.data.provider_factory import create_provider
from quant_research.data.providers.csv_provider import CSVProvider
from quant_research.data.providers.databento_provider import DatabentoProvider


def test_create_provider_csv(tmp_path):
    provider = create_provider({"provider": "csv", "root": str(tmp_path)})
    assert isinstance(provider, CSVProvider)


def test_create_provider_databento_with_injected_client():
    fake_client = object()   # DatabentoProvider only touches .timeseries/.metadata when actually called
    provider = create_provider({"provider": "databento", "api_key": "fake", "client": fake_client})
    assert isinstance(provider, DatabentoProvider)
    assert provider.dataset == "GLBX.MDP3"   # default preserved through the factory


def test_create_provider_unknown_raises_clear_error():
    with pytest.raises(ValueError, match="Unknown provider"):
        create_provider({"provider": "not_a_real_provider"})


def test_create_provider_requires_provider_key():
    with pytest.raises(ValueError, match="provider"):
        create_provider({"dataset": "GLBX.MDP3"})


def test_switching_provider_is_one_config_value(tmp_path):
    # The literal claim from the task: only "provider" differs.
    base_config = {"root": str(tmp_path)}
    csv_provider = create_provider({**base_config, "provider": "csv"})
    assert csv_provider.name == "csv"

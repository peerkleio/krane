# frozen_string_literal: true
require 'test_helper'

class GlobalDeployTaskTest < Krane::TestCase
  include ClusterResourceDiscoveryHelper

  def test_kubeconfig_configured_correctly
    task = Krane::GlobalDeployTask.new(
      context: KubeclientHelper::TEST_CONTEXT,
      logger: logger,
      filenames: ["unknown"],
      kubeconfig: '/some/path.yml',
    )
    assert_equal('/some/path.yml', task.task_config.kubeconfig)
    refute_nil(task.kubeclient_builder, "Expected kubeclient builder.")
  end

  def test_global_kinds_and_prune_allowlist_share_one_discovery_sweep
    stub_raw_apis(success: true, expectation: :expects)
    task = Krane::GlobalDeployTask.new(
      context: KubeclientHelper::TEST_CONTEXT,
      logger: logger,
      filenames: ["unknown"],
    )
    assert_includes(task.global_kinds, "Node")
    assert_includes(task.send(:prune_allowlist), "storage.k8s.io/v1/StorageClass")
  end

  def test_api_resources_discovery_makes_one_kubectl_call_per_deploy
    stub_api_resources(success: true)
    task = Krane::GlobalDeployTask.new(
      context: KubeclientHelper::TEST_CONTEXT,
      logger: logger,
      filenames: ["unknown"],
      api_resources_discovery: true,
    )
    assert_includes(task.global_kinds, "Node")
    assert_includes(task.send(:prune_allowlist), "storage.k8s.io/v1/StorageClass")
  end
end

# frozen_string_literal: true
require 'test_helper'

class ClusterResourceDiscoveryTest < Krane::TestCase
  include ClusterResourceDiscoveryHelper

  def test_fetch_resources_failure
    crd = mocked_cluster_resource_discovery(success: false)
    assert_raises_message(Krane::FatalKubeAPIError, "Error retrieving cluster url:") do
      crd.fetch_resources
    end
  end

  def test_fetch_resources_not_namespaced
    crd = mocked_cluster_resource_discovery
    kinds = crd.fetch_resources(namespaced: false).map { |r| r['kind'] }.uniq
    assert_equal(22, kinds.length)
    %w(MutatingWebhookConfiguration ComponentStatus CustomResourceDefinition).each do |kind|
      assert_includes(kinds, kind)
    end
  end

  def test_fetch_resources_namespaced
    crd = mocked_cluster_resource_discovery
    kinds = crd.fetch_resources(namespaced: true).map { |r| r['kind'] }.uniq
    assert_equal(29, kinds.length)
    %w(ConfigMap CronJob Deployment).each do |kind|
      assert_includes(kinds, kind)
    end
  end

  def test_prunable_global_resources
    crd = mocked_cluster_resource_discovery
    kinds = crd.prunable_resources(namespaced: false).map { |k| k.split('/').last }.uniq
    assert_equal(15, kinds.length)
    %w(PriorityClass StorageClass).each do |expected_kind|
      assert(kinds.one? { |k| k.include?(expected_kind) })
    end
    %w(/node /namespace).each do |black_listed_kind|
      assert_empty(kinds.select { |k| k.downcase.end_with?(black_listed_kind) })
    end
  end

  def test_prunable_namespaced_resources
    crd = mocked_cluster_resource_discovery
    kinds = crd.prunable_resources(namespaced: true).map { |k| k.split('/').last }.uniq

    assert_equal(25, kinds.length)
    %w(ConfigMap CronJob Deployment).each do |expected_kind|
      assert(kinds.one? { |k| k.include?(expected_kind) })
    end
    %w(controllerrevision event).each do |black_listed_kind|
      assert_empty(kinds.select { |k| k.downcase.include?(black_listed_kind) })
    end
  end

  def test_prunable_namespaced_resources_apply_group_version_kind_overrides
    crd = mocked_cluster_resource_discovery
    kinds = crd.prunable_resources(namespaced: true)
    %w(batch/v1/Job networking.k8s.io/v1/NetworkPolicy).each do |expected_kind|
      assert(kinds.one? { |k| k.include?(expected_kind) })
    end
  end

  def test_failed_api_path_is_retried_on_next_fetch
    stub_raw_apis(success: true, expectation: :expects)
    Krane::Kubectl.any_instance.expects(:run)
      .with("get", "--raw", "/apis/batch/v1", attempts: 2, use_namespace: false)
      .returns(["", "transient error", stub(success?: false)])
    crd = Krane::ClusterResourceDiscovery.new(task_config: task_config, namespace_tags: [])

    refute_includes(crd.prunable_resources(namespaced: true), "batch/v1/Job")
    assert_includes(crd.prunable_resources(namespaced: true), "batch/v1/Job")
  end

  def test_api_resources_discovery_maps_rows_like_the_raw_api_sweep
    stub_api_resources(success: true)
    crd = api_resources_cluster_resource_discovery
    resources = crd.fetch_resources(namespaced: true)
    assert_includes(resources, { "verbs" => %w(create delete deletecollection get list patch update watch),
                                 "kind" => "ConfigMap", "apigroup" => "", "version" => "v1" })
    assert_includes(resources, { "verbs" => %w(create delete deletecollection get list patch update watch),
                                 "kind" => "Deployment", "apigroup" => "apps", "version" => "v1" })
    refute_includes(crd.fetch_resources(namespaced: false).map { |r| r["kind"] }, "ConfigMap")
  end

  def test_api_resources_discovery_finds_the_same_group_kinds_as_the_raw_api_sweep
    stub_api_resources(success: true)
    api_resources = api_resources_cluster_resource_discovery
    raw_apis = mocked_cluster_resource_discovery
    group_kinds = ->(rows) { rows.map { |r| r.split("/").values_at(0, -1) }.sort }
    [true, false].each do |namespaced|
      assert_equal(raw_apis.fetch_resources(namespaced: namespaced).map { |r| r.values_at("apigroup", "kind") }.sort,
        api_resources.fetch_resources(namespaced: namespaced).map { |r| r.values_at("apigroup", "kind") }.sort)
      assert_equal(group_kinds.call(raw_apis.prunable_resources(namespaced: namespaced)),
        group_kinds.call(api_resources.prunable_resources(namespaced: namespaced)))
    end
  end

  def test_api_resources_discovery_prunable_resources_use_preferred_versions
    stub_api_resources(success: true)
    crd = api_resources_cluster_resource_discovery
    namespaced = crd.prunable_resources(namespaced: true)
    %w(/v1/ConfigMap apps/v1/Deployment autoscaling/v2/HorizontalPodAutoscaler).each do |gvk|
      assert_includes(namespaced, gvk)
    end
    assert_empty(namespaced.grep(%r{/(ControllerRevision|Event)\z}))
    global = crd.prunable_resources(namespaced: false)
    assert_includes(global, "storage.k8s.io/v1/StorageClass")
    assert_empty(global.grep(%r{/(Namespace|Node)\z}))
  end

  def test_api_resources_discovery_keeps_the_same_kind_in_different_groups
    rows = %w(a.example.com b.example.com).map do |group|
      { "name" => "foos", "namespaced" => true, "group" => group, "version" => "v1", "kind" => "Foo",
        "verbs" => %w(create delete get list patch update watch) }
    end
    Krane::Kubectl.any_instance.expects(:run)
      .with("api-resources", output: "json", attempts: 5, use_namespace: false)
      .returns([{ "resources" => rows }.to_json, "", stub(success?: true)])
    crd = api_resources_cluster_resource_discovery
    assert_equal(%w(a.example.com b.example.com), crd.fetch_resources(namespaced: true).map { |r| r["apigroup"] })
    assert_equal(%w(a.example.com/v1/Foo b.example.com/v1/Foo), crd.prunable_resources(namespaced: true))
  end

  def test_api_resources_discovery_failure
    stub_api_resources(success: false)
    assert_raises_message(Krane::FatalKubeAPIError, "Error retrieving api-resources: the server is currently") do
      api_resources_cluster_resource_discovery.fetch_resources
    end
  end

  private

  def api_resources_cluster_resource_discovery
    config = Krane::TaskConfig.new(task_config.context, task_config.namespace, logger, api_resources_discovery: true)
    Krane::ClusterResourceDiscovery.new(task_config: config, namespace_tags: [])
  end
end

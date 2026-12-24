# frozen_string_literal: true

require 'krane/cluster_resource_discovery'

module Krane
  class TaskConfig
    attr_reader :context, :namespace, :logger, :kubeconfig, :api_resources_discovery

    def initialize(context, namespace, logger = nil, kubeconfig = nil, api_resources_discovery: false)
      @context = context
      @namespace = namespace
      @logger = logger || FormattedLogger.build(@namespace, @context)
      @api_resources_discovery = api_resources_discovery
      @kubeconfig = kubeconfig || ENV['KUBECONFIG']
    end

    def global_kinds
      @global_kinds ||= cluster_resource_discoverer.fetch_resources(namespaced: false).map { |g| g["kind"] }
    end

    def cluster_resource_discoverer
      @cluster_resource_discoverer ||= ClusterResourceDiscovery.new(task_config: self)
    end

    def kubeclient_builder
      @kubeclient_builder ||= KubeclientBuilder.new(kubeconfig: kubeconfig)
    end
  end
end

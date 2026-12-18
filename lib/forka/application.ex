defmodule Forka.Application do
  # See https://hexdocs.pm/elixir/Application.html
  # for more information on OTP Applications
  @moduledoc false

  use Application

  @impl true
  def start(_type, _args) do
    # Before anything can crash: no emailed link reaches an error report (MAX-100)
    :ok = ForkaWeb.LogRedaction.install()

    children = [
      ForkaWeb.Telemetry,
      Forka.Repo,
      {DNSCluster, query: Application.get_env(:forka, :dns_cluster_query) || :ignore},
      {Phoenix.PubSub, name: Forka.PubSub},
      # Sends reset emails off the request path; nothing is persisted (MAX-100)
      {Task.Supervisor, name: Forka.MailTaskSupervisor, max_children: 50},
      # Forka Games Registry & Supervisor
      {Registry, keys: :unique, name: Forka.Games.Registry},
      {DynamicSupervisor, strategy: :one_for_one, name: Forka.GamesSupervisor},
      # Who has a match screen open (MAX-40); needs Forka.PubSub above
      Forka.Games.Presence,
      # Start to serve requests, typically the last entry
      ForkaWeb.Endpoint
    ]

    # See https://hexdocs.pm/elixir/Supervisor.html
    # for other strategies and supported options
    opts = [strategy: :one_for_one, name: Forka.Supervisor]
    Supervisor.start_link(children, opts)
  end

  # Tell Phoenix to update the endpoint configuration
  # whenever the application is updated.
  @impl true
  def config_change(changed, _new, removed) do
    ForkaWeb.Endpoint.config_change(changed, removed)
    :ok
  end
end

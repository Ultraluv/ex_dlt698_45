defmodule ExDlt69845.MixProject do
  use Mix.Project

  @version "0.1.0"
  @source_url "https://github.com/Ultraluv/ex_dlt698_45"

  def project do
    [
      app: :ex_dlt698_45,
      version: @version,
      elixir: "~> 1.15",
      description:
        "Pure Elixir DL/T 698.45 (2017 & 2026) protocol library with dual-version framing, A-XDR codecs, OTP session, and TCP server.",
      source_url: @source_url,
      homepage_url: @source_url,
      deps: deps(),
      package: package(),
      docs: docs(),
      dialyzer: dialyzer()
    ]
  end

  defp deps do
    [
      {:telemetry, "~> 1.4"},
      {:credo, "~> 1.7", only: [:dev, :test], runtime: false},
      {:dialyxir, "~> 1.4", only: [:dev, :test], runtime: false},
      {:ex_doc, "~> 0.34", only: :dev, runtime: false}
    ]
  end

  defp package do
    [
      name: "ex_dlt698_45",
      files: ~w(lib examples mix.exs README.md CHANGELOG.md LICENSE .formatter.exs),
      licenses: ["MIT"],
      links: %{
        "GitHub" => @source_url,
        "Changelog" => "#{@source_url}/blob/main/CHANGELOG.md"
      }
    ]
  end

  defp docs do
    [
      main: "readme",
      source_url: @source_url,
      source_ref: "v#{@version}",
      extras: ["README.md", "CHANGELOG.md", "LICENSE"],
      groups_for_modules: [
        "Core & Framing": [
          ExDlt69845,
          ExDlt69845.Frame,
          ExDlt69845.Frame.Address,
          ExDlt69845.Frame.Fragment,
          ExDlt69845.Frame.Management,
          ExDlt69845.Framer,
          ExDlt69845.Link.Fragmenter,
          ExDlt69845.Link.QoS,
          ExDlt69845.PubSub,
          ExDlt69845.Codec.JSON
        ],
        "Client, Session & Server": [
          ExDlt69845.Client,
          ExDlt69845.Connection,
          ExDlt69845.Session,
          ExDlt69845.Server
        ],
        "APDU & Data": [
          ExDlt69845.APDU,
          ExDlt69845.DAR,
          ExDlt69845.APDU.Data,
          ExDlt69845.APDU.Link,
          ExDlt69845.APDU.Connect,
          ExDlt69845.APDU.Release,
          ExDlt69845.APDU.Get,
          ExDlt69845.APDU.Set,
          ExDlt69845.APDU.Action,
          ExDlt69845.APDU.Report,
          ExDlt69845.APDU.Proxy,
          ExDlt69845.APDU.Compact,
          ExDlt69845.APDU.Security,
          ExDlt69845.SecurityProvider
        ],
        Transports: [
          ExDlt69845.Transport,
          ExDlt69845.Transport.TCP,
          ExDlt69845.Transport.Serial,
          ExDlt69845.Transport.Virtual,
          ExDlt69845.VirtualBus
        ],
        "Diagnostics & Telemetry": [
          ExDlt69845.ObjectId,
          ExDlt69845.ObjectId.Info,
          ExDlt69845.Query,
          ExDlt69845.Telemetry,
          Mix.Tasks.Dlt698
        ]
      ]
    ]
  end

  defp dialyzer do
    [
      plt_add_apps: [:mix],
      plt_file: {:no_warn, "priv/plts/project.plt"}
    ]
  end
end

defmodule Forka.Mailer.ApiClient do
  @moduledoc """
  Production's HTTP client for the email provider: `Swoosh.ApiClient.Req` with a limit on
  the size of the answer (MAX-100, security S9).

  Resend answers with a few hundred bytes. An answer past the limit stops being read and
  is an error, so a wrong or hostile one cannot fill the memory.
  """
  @behaviour Swoosh.ApiClient

  alias Swoosh.ApiClient.Req, as: ReqClient
  alias Swoosh.Email

  @max_response_bytes 65_536

  @doc "Starts what `Swoosh.ApiClient.Req` needs."
  @impl true
  @spec init() :: :ok
  def init, do: ReqClient.init()

  @doc "Posts to the provider and returns `{:error, :response_too_large}` past the limit."
  @impl true
  @spec post(binary(), [{binary(), binary()}], iodata(), Email.t()) ::
          {:ok, pos_integer(), [{binary(), binary()}], binary()} | {:error, term()}
  def post(url, headers, body, %Email{} = email) do
    options = Keyword.put(email.private[:client_options] || [], :into, &collect/2)
    email = Email.put_private(email, :client_options, options)

    case ReqClient.post(url, headers, body, email) do
      {:ok, _status, _headers, response} when byte_size(response) > @max_response_bytes ->
        {:error, :response_too_large}

      result ->
        result
    end
  end

  defp collect({:data, chunk}, {request, %{body: body} = response}) do
    response = %{response | body: body <> chunk}

    case byte_size(response.body) > @max_response_bytes do
      true -> {:halt, {request, response}}
      false -> {:cont, {request, response}}
    end
  end
end

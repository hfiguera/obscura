defmodule Obscura.Internal.CredentialFields do
  @moduledoc false

  # Match whole names. Substrings such as "key" and "token" also occur in
  # ordinary fields like public_key, token_count and tokenizer.
  @names ~w(
    password password_hash hashed_password password_digest encrypted_password
    password_confirmation password_confirm confirm_password
    current_password old_password new_password new_password_confirmation
    passwd passphrase passcode otp one_time_password pin
    authorization proxy_authorization http_authorization x_authorization x_forwarded_authorization
    cookie set_cookie http_cookie session session_id session_key session_token
    api_key x_api_key api_secret x_api_secret api_token x_api_token access_key private_key
    secret secret_key secret_key_base client_secret x_client_secret client_assertion
    secret_access_key aws_secret_access_key aws_session_token x_amz_security_token
    credential credentials auth token bearer bearer_token jwt access_token
    refresh_token id_token auth_token authentication_token authorization_token
    x_token x_auth_token x_access_token x_session_token x_refresh_token
    csrf csrf_token x_csrf_token xsrf xsrf_token x_xsrf_token authenticity_token
    reset_token password_reset_token reset_password_token
  ) |> MapSet.new(&String.replace(&1, "_", ""))

  @spec sensitive?(term()) :: boolean()
  def sensitive?(key) when is_atom(key), do: sensitive?(Atom.to_string(key))

  def sensitive?(key) when is_binary(key) do
    name = for <<byte <- key>>, byte not in [?-, ?_, ?., ?\s], into: "", do: <<byte>>
    MapSet.member?(@names, String.downcase(name, :ascii))
  end

  def sensitive?(_key), do: false
end

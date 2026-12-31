defmodule Obscura.Eval.PresidioCompatibility.GLiNEROptions do
  @moduledoc false

  alias Obscura.Recognizer.GLiNER.LabelMap

  @hybrid_gliner_open_class_thresholds %{
    "person" => 0.5,
    "organization" => 0.5,
    "location" => 0.5
  }
  @urchade_train_selected_thresholds %{
    "person" => 0.5,
    "organization" => 0.9,
    "location" => 0.5
  }

  def gliner_opts(serving, opts) do
    [
      serving: serving,
      model: Keyword.get(opts, :gliner_model, :knowledgator_gliner_pii_base_v1),
      label_profile: Keyword.get(opts, :gliner_label_profile, :hybrid_core),
      threshold: Keyword.get(opts, :gliner_threshold, 0.5),
      per_label_thresholds: Keyword.get(opts, :gliner_per_label_thresholds, %{}),
      flat_ner: Keyword.get(opts, :gliner_flat_ner, true),
      multi_label: Keyword.get(opts, :gliner_multi_label, false)
    ]
  end

  def hybrid_gliner_opts(serving, opts) do
    label_profile = Keyword.get(opts, :gliner_label_profile, :open_class)

    opts =
      opts
      |> Keyword.put_new(:gliner_label_profile, :open_class)
      |> Keyword.put_new(
        :gliner_per_label_thresholds,
        default_hybrid_gliner_thresholds(label_profile, opts)
      )

    gliner_opts(serving, opts)
  end

  def gliner_serving_opts(opts, profile) do
    model =
      Keyword.get_lazy(opts, :gliner_model, fn ->
        if profile in [:hybrid_gliner_urchade, :hybrid_gliner_urchade_native],
          do: :urchade_gliner_multi_pii_v1,
          else: :knowledgator_gliner_pii_base_v1
      end)

    Keyword.put(opts, :model, model)
  end

  def gliner_label_profile(profile, opts)
      when profile in [
             :hybrid_gliner_ortex,
             :hybrid_gliner_urchade,
             :hybrid_gliner_urchade_native
           ],
      do: Keyword.get(opts, :gliner_label_profile, :open_class)

  def gliner_label_profile(_profile, opts),
    do: Keyword.get(opts, :gliner_label_profile, :hybrid_core)

  def gliner_per_label_thresholds(profile, opts)
      when profile in [
             :hybrid_gliner_ortex,
             :hybrid_gliner_urchade,
             :hybrid_gliner_urchade_native
           ] do
    opts
    |> selected_gliner_thresholds()
    |> normalize_gliner_thresholds()
  end

  def gliner_per_label_thresholds(_profile, opts),
    do: Keyword.get(opts, :gliner_per_label_thresholds, %{})

  defp selected_gliner_thresholds(opts) do
    case Keyword.get(opts, :threshold_sweep_data) do
      %{best: %{per_label_thresholds: thresholds}} ->
        thresholds

      _none ->
        Keyword.get(opts, :gliner_per_label_thresholds, default_gliner_thresholds(opts))
    end
  end

  @doc false
  def gliner_label_threshold_candidates(opts, _profile) do
    base =
      opts
      |> Keyword.get(:gliner_per_label_thresholds, default_gliner_thresholds(opts))
      |> normalize_gliner_thresholds()

    values =
      opts
      |> Keyword.get(:label_threshold_values)
      |> case do
        nil ->
          %{
            "person" => [0.45, 0.5, 0.55],
            "organization" => [0.45, 0.5, 0.55, 0.6],
            "location" => [0.4, 0.45, 0.5, 0.55]
          }

        values ->
          normalize_gliner_threshold_values(values)
      end

    ([base] ++
       Enum.flat_map(values, fn {label, label_values} ->
         Enum.map(label_values, fn value -> Map.put(base, label, value) end)
       end))
    |> Enum.uniq()
  end

  defp normalize_gliner_thresholds(thresholds) when is_map(thresholds) or is_list(thresholds) do
    Map.new(thresholds, fn {label, threshold} ->
      {label |> to_string() |> String.downcase(), threshold}
    end)
  end

  defp normalize_gliner_threshold_values(values) when is_map(values) or is_list(values) do
    Map.new(values, fn {label, thresholds} ->
      {label |> to_string() |> String.downcase(), thresholds}
    end)
  end

  defp default_hybrid_gliner_thresholds(:open_class, _opts),
    do: @hybrid_gliner_open_class_thresholds

  defp default_hybrid_gliner_thresholds(_profile, _opts), do: %{}

  defp default_gliner_thresholds(opts) do
    threshold = Keyword.get(opts, :gliner_threshold, 0.5)
    profile = Keyword.get(opts, :gliner_label_profile, :open_class)

    case LabelMap.labels(profile) do
      {:ok, labels} -> Map.new(labels, &{&1, threshold})
      {:error, _reason} -> %{}
    end
  end

  def urchade_thresholds, do: @urchade_train_selected_thresholds
end

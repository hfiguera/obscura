# Why Did Turning Off Date Recognition Expose an Account Number?

When I stopped asking Microsoft Presidio to hide dates in a set of
synthetic documents, an account number showed up in the redacted text.
So did an employee ID.

I went back to the first run to see what had hidden the account number.
Presidio had replaced all eleven characters with `<DATE_TIME>`.
I hadn’t asked it to look for account numbers.

I tried a few made-up numbers until I could reproduce it in one sentence.
Suppose I need a colleague to make a call on Friday. They need to know
the day, but I don’t want to send them the account number.

```text
Please call about AB-24-10293 on Friday.
```

![Presidio replaces both AB-24-10293 and Friday with DATE_TIME tokens. Disabling dates exposes both. With dates off and a separate account rule, only the number is replaced.](media/better-pii-detection-did-we-hide-more/account-number.png)

*These are Presidio’s actual outputs for the sentence I made up. I kept this example and the account rule out of the benchmark.*

Look at the two replacements in the first run. Presidio gave
`AB-24-10293` and Friday the same label. When I took `DATE_TIME`
out of the request so my colleague could see Friday, both came back.

If I’d only checked that `AB-24-10293` was gone, the first run would
have passed my test. What would that tell me about the next account
number we issue?

For the last run I kept dates off and gave Presidio a rule for our
account format. This time I could see `<ACCOUNT>` in the output,
and my colleague could see Friday.

## Why I Tried Removing Dates

I was comparing [Obscura 0.5.2](https://hexdocs.pm/obscura/0.5.2/efficient.html)
with [Presidio 2.2.366](https://github.com/microsoft/presidio/tree/a4ed7289a0c0d2b5d5042951af1cb8c55681d6dd).
For Obscura I used `:efficient`, our profile for
general-purpose production PII detection in English on a CPU.
Both engines used spaCy’s `en_core_web_lg` 3.8.0 weights. The
[previous article](beyond-regex-why-we-shipped-a-cpu-profile-for-pii-detection.md)
explains which parts Obscura uses.

I picked [PrivacyBench+](https://huggingface.co/datasets/Tracer-ML/PrivacyBench-Plus)
because we hadn’t used it to develop Obscura. I started with its
synthetic workplace chats. The benchmark labels names, usernames,
organizations and email addresses in those messages. It doesn’t label
dates.

So if someone writes “Let’s meet on Friday,” a detector can recognize
Friday correctly and lose points for hiding it. Of the 12,689 characters
the scorer counted against Presidio’s precision, 10,631 came from date
and time replacements.

I ran both engines again on the original messages. Of the ten
entity types I’d requested, I removed just one, `DATE_TIME`.
Presidio’s character F1 went from **63.58% to 78.96%**.

![On 1,727 chats, removing dates changed Obscura’s character F1 from 78.20% to 78.28% and Presidio’s from 63.58% to 78.96%. Both fully hid 2,050 of 2,868 labeled spans in each run.](media/better-pii-detection-did-we-hide-more/score-and-coverage.png)

*Each span is a piece of text the benchmark marked as sensitive. I counted it as hidden only if the redaction covered every character.*

Presidio changed its redactions in 776 messages. Obscura changed seven.
I compared the two runs for each engine, character by character. In all
1,727 chats, the same labeled characters stayed hidden and the same ones
stayed visible.

F1 combines precision and recall. Presidio’s precision went up because
it hid less text outside the labels. Its recall stayed at 70.71%.
I wanted to see if the same thing had happened on the documents.

## Why the Page Count Stayed at 127

Presidio’s F1 went up again. This time it hid two fewer values in
full. How many pages still had sensitive text showing?

| Presidio on 150 pages | With dates | Without dates |
| --- | ---: | ---: |
| Character F1 | 56.82% | 68.56% |
| Fully hidden spans out of 3,882 | 2,862 | 2,860 |
| Pages with labeled text still visible | 127 | 127 |

I checked the page IDs. They were **the same 127 pages**.

The account number was on a page where Presidio had already missed
something else. So was the employee ID, on a different page. Both
pages already counted toward the 127. Exposing another value on each
one didn’t change that count.

I checked what had covered the employee ID in the first run.
`<DATE_TIME>` again.

Obscura left both values visible with dates on or off. Neither request
included a rule for account numbers or employee IDs. I’d need to give
either engine a way to recognize them.

## The Test I’d Keep

I wanted to give Obscura the same rule I’d given Presidio. For this
example, suppose our application reserves `AB-` followed by two digits,
a hyphen and five more digits for account numbers.

The custom recognizer worked on its own. When I passed it to the
prepared Efficient profile in Obscura 0.5.2 and asked for `:account`,
I got `{:error, {:unsupported_entities, [:account]}}`.

That’s a limitation of this version. When the
[Efficient runtime builds its recognizer list](https://github.com/hfiguera/obscura/blob/v0.5.2/lib/obscura/profile/runtime.ex#L216-L221),
it replaces the list I passed in. I’d prefer to do this in one call.
For now I run the account recognizer first and pass the resulting text
to Efficient.

In this test, `account` is the custom recognizer, `runtime` is the
prepared Efficient profile and `@types` is the original list of ten
entity types.

```elixir
test "hide the account and keep the day", %{runtime: runtime, account: account} do
  text = "Please call about AB-24-10293 on Friday."

  {:ok, first} =
    Obscura.redact(text,
      entities: [:account],
      recognizers: [account],
      operators: %{account: %{type: :replace, value: "[ACCOUNT]"}}
    )

  assert [%{entity: :account}] = first.items

  types = List.delete(@types, :date_time)
  {:ok, result} = Obscura.redact(first.text, profile: runtime, entities: types)
  assert result.text == "Please call about [ACCOUNT] on Friday."
end
```

If an order number can look exactly like an account number, I’d want
to know which field it came from before applying that rule.

I’d keep both assertions. The first checks that the recognizer found
an account. The second checks what my colleague actually gets.
If I send them “Please call about [ACCOUNT] on [DATE_TIME],” they
still have to call me to ask when.

*The [results and replay scripts](media/better-pii-detection-did-we-hide-more/coverage-study.zip) include the Elixir and Python examples and both benchmark runs. Of 1,962 records from two fictional workplaces, the scorer skipped 85 with unresolved annotations. The scores cover direct PII only.*

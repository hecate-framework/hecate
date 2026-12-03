---
description: Send the cover image of a book with a multipart request and read what the API kept.
order: 1
---

# Upload a cover image

*How do I attach a cover to a book?*

Send a `PUT` request to `/books/{id}/cover` with the media type `multipart/form-data`. The request has a bearer
token, a part named `cover` with a PNG or JPEG image, and an optional part named `alt` with a description.

```sh
curl -X PUT http://127.0.0.1:8080/books/1/cover \
  -H "Authorization: Bearer s3cret" \
  -F "alt=A grey cover with a lantern" \
  -F "cover=@dispossessed.png;type=image/png"
```

The answer is `201`. The API decides the file name (`cover-1.png`) and reports the name you sent as data.

A file that is not a PNG or a JPEG is refused with `415`, whatever its name or its declared media type. A cover larger
than 512 KiB is refused with `413`.

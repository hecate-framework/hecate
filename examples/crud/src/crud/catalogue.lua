-- The service of the catalogue. Each method is one unit of work: it borrows a
-- connection from the pool, and writes in one transaction.
local core = require("hecate.core")
local sql = require("hecate.sql")
local orm = require("hecate.orm")
local hecate = require("hecate")
local entities = require("crud.entities")
local problems = require("crud.problems")

local Author, Book = entities.Author, entities.Book

---@class crud.Catalogue
---@overload fun(pool: hecate.sql.Pool): crud.Catalogue
local Catalogue = core.class("Catalogue")

function Catalogue:init(pool) self._pool = pool end

--- The container closes its singletons when the application stops.
function Catalogue:__close() self._pool:close() end

local function book_view(book)
  return {
    id = book.id,
    title = book.title,
    isbn = book.isbn,
    published = book.published,
    author_id = book.author_id,
  }
end

local function author_view(author)
  local books = {}
  for index, book in ipairs(author.books or {}) do
    books[index] = book_view(book)
  end
  return { id = author.id, name = author.name, books = books }
end

local function new_book(uow, new, author_id)
  local book = uow:add(core.allocate(Book))
  book.title, book.isbn = new.title, new.isbn
  book.published, book.author_id = new.published, author_id
  return book
end

-- Commits, and turns a refused unique constraint into a problem of the domain.
local function commit(uow)
  local ok, failure = pcall(uow.commit, uow)
  if ok then return end
  if core.is_instance_of(failure, sql.IntegrityViolationError)
    and failure.context.kind == "unique" then
    error(problems.DuplicateIsbn({
      detail = "A book with this ISBN is already in the catalogue.",
    }))
  end
  error(failure, 0)
end

--- Raises the 404 of a missing resource.
---@return any
local function missing(what)
  error(hecate.problem.NotFound({ detail = "No " .. what .. " has this id." }))
end

--- Adds an author and, in the same transaction, their first books: either
--- everything is written or nothing is.
function Catalogue:add_author(new)
  local uow <close> = orm.UnitOfWork(self._pool)
  return sql.transaction(uow:connection(), function()
    local author = uow:add(core.allocate(Author))
    author.name = new.name
    commit(uow) -- the database generates the id that the books need
    local books = {}
    for index, book in ipairs(new.books or {}) do
      books[index] = new_book(uow, book, author.id)
    end
    commit(uow)
    author.books = books
    return author_view(author)
  end)
end

function Catalogue:find_author(id)
  local uow <close> = orm.UnitOfWork(self._pool)
  local author = uow:repository(Author):find(id) or missing("author")
  uow:load({ author }, { "books" })
  return author_view(author)
end

function Catalogue:add_book(new)
  local uow <close> = orm.UnitOfWork(self._pool)
  if not uow:repository(Author):find(new.author_id) then
    error(problems.UnknownAuthor({ detail = "No author has this id." }))
  end
  local book = new_book(uow, new, new.author_id)
  commit(uow)
  return book_view(book)
end

--- One page of the books, in the order of their ids.
function Catalogue:list_books(limit, offset)
  local uow <close> = orm.UnitOfWork(self._pool)
  local repository = uow:repository(Book)
  local page = repository:all({
    order = { orm.of(Book):attribute("id"):ascending() },
    limit = limit,
    offset = offset,
  })
  local views = {}
  for index, book in ipairs(page) do views[index] = book_view(book) end
  return views
end

function Catalogue:find_book(id)
  local uow <close> = orm.UnitOfWork(self._pool)
  local book = uow:repository(Book):find(id) or missing("book")
  return book_view(book)
end

--- Changes the attributes that `changes` names: the unit of work finds them by
--- comparing with the values it read.
function Catalogue:change_book(id, changes)
  local uow <close> = orm.UnitOfWork(self._pool)
  local book = uow:repository(Book):find(id) or missing("book")
  book.title = changes.title or book.title
  book.published = changes.published or book.published
  commit(uow)
  return book_view(book)
end

function Catalogue:remove_book(id)
  local uow <close> = orm.UnitOfWork(self._pool)
  local book = uow:repository(Book):find(id) or missing("book")
  uow:remove(book)
  commit(uow)
end

return core.finalise(Catalogue)

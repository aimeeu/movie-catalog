from datetime import datetime, timezone

from .extensions import db


def _utcnow():
    return datetime.now(timezone.utc)


class User(db.Model):
    id = db.Column(db.Integer, primary_key=True)
    username = db.Column(db.String(80), unique=True, nullable=False)
    password_hash = db.Column(db.String(255), nullable=False)


class Category(db.Model):
    category_idnt = db.Column(db.Integer, primary_key=True)
    name = db.Column(db.String(120), nullable=False)
    create_dt = db.Column(db.DateTime, default=_utcnow)
    create_by = db.Column(db.Integer, db.ForeignKey(User.id))
    modify_dt = db.Column(db.DateTime, default=_utcnow, onupdate=_utcnow)
    user = db.relationship(User)

    @property
    def serialize(self):
        return {
            "category_idnt": self.category_idnt,
            "name": self.name,
        }


class Movie(db.Model):
    movie_idnt = db.Column(db.Integer, primary_key=True)
    title = db.Column(db.String(250), nullable=False)
    description = db.Column(db.String(1000), nullable=False)
    poster_img_url = db.Column(db.String(500), nullable=False)
    trailer_url = db.Column(db.String(500), nullable=False)
    create_dt = db.Column(db.DateTime, default=_utcnow)
    create_by = db.Column(db.Integer, db.ForeignKey(User.id))
    modify_dt = db.Column(db.DateTime, default=_utcnow, onupdate=_utcnow)
    category_idnt = db.Column(db.Integer, db.ForeignKey(Category.category_idnt), nullable=False)
    user = db.relationship(User)
    category = db.relationship(Category)

    @property
    def serialize(self):
        return {
            "movie_idnt": self.movie_idnt,
            "title": self.title,
            "description": self.description,
            "poster_img_url": self.poster_img_url,
            "trailer_url": self.trailer_url,
            "category": self.category.serialize,
            "created_by_username": self.user.username if self.user else None,
            "create_dt": self.create_dt.isoformat() if self.create_dt else None,
            "modify_dt": self.modify_dt.isoformat() if self.modify_dt else None,
        }

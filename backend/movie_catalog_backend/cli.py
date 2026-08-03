import click
from flask.cli import with_appcontext

from .extensions import db
from .seed_data import load_data


@click.command("seed-db")
@click.option("--drop", is_flag=True, help="Drop all tables before seeding")
@with_appcontext
def seed_db(drop):
    if drop:
        db.drop_all()
    db.create_all()
    load_data()
    click.echo("Database seeded")


def register_cli(app):
    app.cli.add_command(seed_db)
